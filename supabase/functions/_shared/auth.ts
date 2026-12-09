// Authentication and authorization helpers for Edge Functions.
// User identity always comes from a verified JWT; device identity always comes
// from x-device-id + x-device-secret with a constant-time SHA-256 comparison.
import {
  createClient,
  type SupabaseClient,
  type User,
} from "npm:@supabase/supabase-js@2";
import { createRemoteJWKSet, jwtVerify } from "npm:jose@5";
import { ApiError, ensureNoError } from "./envelope.ts";
import {
  constantTimeEqualHex,
  isUuid,
  sha256Hex,
} from "./validation.ts";

export type Role = "unset" | "parent" | "child";

export interface ProfileRow {
  id: string;
  role: Role;
  display_name: string;
}

export interface UserIdentity {
  user: User;
  emailVerified: boolean;
  accessToken: string;
}

export interface AuthContext extends UserIdentity {
  profile: ProfileRow;
}

export interface DeviceRow {
  id: string;
  family_id: string;
  child_user_id: string;
  secret_hash: string | null;
  status: "pending" | "active" | "revoked";
  credential_revoked_at: string | null;
  display_name: string;
  policy_version: number;
  last_seen_at: string | null;
  battery_level: number | null;
  is_charging: boolean | null;
  enforcement_mode: "none" | "device_admin" | "device_owner";
}

let cachedClient: SupabaseClient | null = null;

/** Service-role client. Called only from Edge Functions server-side. */
export function getServiceClient(): SupabaseClient {
  if (cachedClient) return cachedClient;
  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) {
    throw new ApiError(
      "server_misconfigured",
      "The backend is missing required server configuration.",
      503,
    );
  }
  cachedClient = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { "X-Client-Info": "parentcontrol-edge/1" } },
  });
  return cachedClient;
}

function bearerToken(req: Request): string {
  const header = req.headers.get("authorization") ?? "";
  const match = /^Bearer\s+(\S+)$/i.exec(header);
  if (!match || match[1].length < 20) {
    throw new ApiError("unauthorized", "Sign in to continue.", 401);
  }
  return match[1];
}

function defaultFirebaseProjectId(): string {
  try {
    return Deno.env.get("FIREBASE_PROJECT_ID") ?? "parent-control-prod";
  } catch {
    return "parent-control-prod";
  }
}

const FIREBASE_JWKS = createRemoteJWKSet(
  new URL(
    "https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com",
  ),
);

export type KeyLookup = Parameters<typeof jwtVerify>[1];

export async function verifyFirebaseUser(
  token: string,
  jwks: KeyLookup = FIREBASE_JWKS,
  projectId: string = defaultFirebaseProjectId(),
): Promise<User | null> {
  try {
    const { payload } = await jwtVerify(token, jwks, {
      algorithms: ["RS256"],
      issuer: `https://securetoken.google.com/${projectId}`,
      audience: projectId,
    });
    const uid = typeof payload.sub === "string" ? payload.sub : "";
    if (uid.length < 1 || uid.length > 128) return null;
    if (typeof payload.iat !== "number" || !Number.isFinite(payload.iat)) {
      return null;
    }
    const email = typeof payload.email === "string" ? payload.email : undefined;
    const emailVerified = payload.email_verified === true;
    const roleClaim = typeof payload.role === "string" ? payload.role : undefined;
    return {
      id: uid,
      app_metadata: {
        provider: "firebase",
        ...(roleClaim ? { firebase_role: roleClaim } : {}),
      },
      user_metadata: {
        display_name: typeof payload.name === "string" ? payload.name : undefined,
      },
      aud: "authenticated",
      role: roleClaim,
      created_at: new Date().toISOString(),
      email,
      email_confirmed_at: emailVerified ? new Date().toISOString() : undefined,
    } as User;
  } catch {
    return null;
  }
}

/**
 * Validates the caller JWT with Supabase Auth (or Firebase Third-Party Auth)
 * without requiring an application profile row. Used exclusively by lifecycles
 * (such as account deletion retries) that must proceed even if the user
 * profile has already been removed.
 */
export async function requireAuthUser(
  req: Request,
  db: SupabaseClient,
): Promise<UserIdentity> {
  const token = bearerToken(req);
  let user: User | null = null;
  try {
    const { data, error } = await db.auth.getUser(token);
    if (!error && data.user) {
      user = data.user;
    }
  } catch {
    user = null;
  }
  if (!user) {
    user = await verifyFirebaseUser(token);
  }
  if (!user) {
    throw new ApiError("unauthorized", "Your session is not valid. Sign in again.", 401);
  }
  const emailVerified = Boolean(user.email_confirmed_at);
  return { user, emailVerified, accessToken: token };
}

/**
 * Validates the caller JWT with Supabase Auth, loads the profile and (when
 * requested) requires a confirmed email address.
 */
export async function requireUser(
  req: Request,
  db: SupabaseClient,
  options: { requireVerifiedEmail?: boolean; allowBootstrapProfile?: boolean } = {},
): Promise<AuthContext> {
  const { user, emailVerified, accessToken } = await requireAuthUser(req, db);
  const isFirebase = user.app_metadata?.provider === "firebase";

  if (options.requireVerifiedEmail && !emailVerified) {
    throw new ApiError(
      "email_not_verified",
      "Confirm your email address before continuing.",
      403,
    );
  }

  let profileQuery = db
    .from("profiles")
    .select("id, role, display_name");
  profileQuery = isFirebase
    ? profileQuery.eq("firebase_uid", user.id).limit(2)
    : profileQuery.eq("id", user.id).limit(2);

  const profileResult = await profileQuery;
  ensureNoError(profileResult);
  const rows = (profileResult.data ?? []) as ProfileRow[];
  if (rows.length > 1) {
    throw new ApiError(
      "profile_ambiguous",
      "Multiple profiles matched this identity. Contact support.",
      409,
    );
  }
  let row: ProfileRow | null = rows[0] ?? null;

  if (!row && isFirebase && options.allowBootstrapProfile) {
    const rawName = typeof user.user_metadata?.display_name === "string"
      ? user.user_metadata.display_name.trim()
      : "";
    const displayName = rawName.length > 0 ? rawName.slice(0, 60) : "User";
    const inserted = await db
      .from("profiles")
      .insert({
        firebase_uid: user.id,
        role: "unset",
        display_name: displayName,
      })
      .select("id, role, display_name")
      .single();
    ensureNoError(inserted);
    row = inserted.data as ProfileRow;
  }

  if (!row) {
    throw new ApiError(
      "profile_missing",
      "The account profile is not ready yet. Try again shortly.",
      403,
    );
  }
  if (row.role !== "unset" && row.role !== "parent" && row.role !== "child") {
    throw new ApiError("profile_invalid", "The account profile is invalid.", 403);
  }
  // Normalize user.id to the internal profile UUID so all downstream queries,
  // foreign keys, and audit logs preserve UUID integrity.
  const resolvedUser: User = { ...user, id: row.id };
  return { user: resolvedUser, profile: row, emailVerified, accessToken };
}

export function requireRole(profile: ProfileRow, role: "parent" | "child"): void {
  if (profile.role !== role) {
    throw new ApiError(
      "role_required",
      role === "parent"
        ? "A parent account is required for this action."
        : "A child account is required for this action.",
      403,
    );
  }
}

async function loadFamily(
  db: SupabaseClient,
  familyId: string,
): Promise<{ id: string; deleted_at: string | null }> {
  const { data, error } = await db
    .from("families")
    .select("id, deleted_at")
    .eq("id", familyId)
    .maybeSingle();
  ensureNoError({ error });
  if (!data || (data as { deleted_at: string | null }).deleted_at) {
    throw new ApiError("forbidden", "You do not have access to this family.", 403);
  }
  return data as { id: string; deleted_at: string | null };
}

export interface MembershipRow {
  id: string;
  family_id: string;
  user_id: string;
  role: "parent" | "child";
  status: "active" | "removed";
}

async function loadMembership(
  db: SupabaseClient,
  userId: string,
  familyId: string,
): Promise<MembershipRow | null> {
  const { data, error } = await db
    .from("family_members")
    .select("id, family_id, user_id, role, status")
    .eq("family_id", familyId)
    .eq("user_id", userId)
    .eq("status", "active")
    .maybeSingle();
  ensureNoError({ error });
  return (data as MembershipRow | null) ?? null;
}

export async function assertFamilyMember(
  db: SupabaseClient,
  userId: string,
  familyId: string,
): Promise<MembershipRow> {
  await loadFamily(db, familyId);
  const membership = await loadMembership(db, userId, familyId);
  if (!membership) {
    throw new ApiError("forbidden", "You do not have access to this family.", 403);
  }
  return membership;
}

export async function assertFamilyParent(
  db: SupabaseClient,
  userId: string,
  familyId: string,
): Promise<MembershipRow> {
  await loadFamily(db, familyId);
  const membership = await loadMembership(db, userId, familyId);
  if (!membership || membership.role !== "parent") {
    throw new ApiError("forbidden", "A parent in this family is required.", 403);
  }
  return membership;
}

export async function assertChildMembership(
  db: SupabaseClient,
  userId: string,
  familyId: string,
): Promise<MembershipRow> {
  await loadFamily(db, familyId);
  const membership = await loadMembership(db, userId, familyId);
  if (!membership || membership.role !== "child") {
    throw new ApiError(
      "forbidden",
      "An active child membership in this family is required.",
      403,
    );
  }
  return membership;
}

export async function assertFamilyOwner(
  db: SupabaseClient,
  userId: string,
  familyId: string,
): Promise<{ id: string; owner_id: string; settings: Record<string, unknown> }> {
  const { data, error } = await db
    .from("families")
    .select("id, owner_id, settings, deleted_at")
    .eq("id", familyId)
    .maybeSingle();
  ensureNoError({ error });
  const family = data as
    | { id: string; owner_id: string; settings: Record<string, unknown>; deleted_at: string | null }
    | null;
  if (!family || family.deleted_at) {
    throw new ApiError("forbidden", "You do not have access to this family.", 403);
  }
  await assertFamilyParent(db, userId, familyId);
  if (family.owner_id !== userId) {
    throw new ApiError(
      "owner_required",
      "Only the family owner can change this setting.",
      403,
    );
  }
  return family;
}

/** Loads an active device and verifies that the caller is a parent in its family. */
export async function requireActiveDeviceForParent(
  db: SupabaseClient,
  userId: string,
  deviceId: string,
): Promise<DeviceRow> {
  const { data, error } = await db
    .from("devices")
    .select(
      "id, family_id, child_user_id, secret_hash, status, credential_revoked_at, display_name, policy_version, last_seen_at, battery_level, is_charging, enforcement_mode",
    )
    .eq("id", deviceId)
    .maybeSingle();
  ensureNoError({ error });
  const device = data as DeviceRow | null;
  if (!device) {
    throw new ApiError("device_not_found", "The device was not found.", 404);
  }
  await assertFamilyParent(db, userId, device.family_id);
  if (device.status !== "active") {
    throw new ApiError("device_not_active", "The device is not active.", 403);
  }
  return device;
}

/**
 * Device proof: x-device-id + x-device-secret. A user JWT or device id alone is
 * never accepted.
 */
export async function requireDevice(
  req: Request,
  db: SupabaseClient,
): Promise<DeviceRow> {
  const deviceId = req.headers.get("x-device-id") ?? "";
  const secret = req.headers.get("x-device-secret") ?? "";
  if (!deviceId || !secret) {
    throw new ApiError(
      "device_auth_required",
      "Device credentials are required.",
      401,
    );
  }
  if (!isUuid(deviceId) || secret.length < 16 || secret.length > 512) {
    throw new ApiError(
      "invalid_device_credentials",
      "Device credentials are not valid.",
      401,
    );
  }

  const { data, error } = await db
    .from("devices")
    .select(
      "id, family_id, child_user_id, secret_hash, status, credential_revoked_at, display_name, policy_version, last_seen_at, battery_level, is_charging, enforcement_mode",
    )
    .eq("id", deviceId)
    .maybeSingle();
  ensureNoError({ error });
  const device = data as DeviceRow | null;

  const digest = await sha256Hex(secret);
  if (!device || !device.secret_hash) {
    // Still run a comparison so unknown ids and wrong secrets are similar.
    constantTimeEqualHex(digest, "0".repeat(64));
    throw new ApiError(
      "invalid_device_credentials",
      "Device credentials are not valid.",
      401,
    );
  }
  if (!constantTimeEqualHex(digest, device.secret_hash)) {
    throw new ApiError(
      "invalid_device_credentials",
      "Device credentials are not valid.",
      401,
    );
  }
  if (device.status !== "active" || device.credential_revoked_at !== null) {
    throw new ApiError(
      "device_revoked",
      "This device credential was revoked. Link the device again.",
      403,
    );
  }
  return device;
}
