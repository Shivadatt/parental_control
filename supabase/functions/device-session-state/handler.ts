// device-session-state handler: read-only device-authenticated session state
// check for the Android Child foreground-service watchdog.
//
// verify_jwt=false; every POST request authenticates via requireDevice
// (x-device-id + x-device-secret) and validates session_id ownership against
// both device.id and device.child_user_id.
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import { getServiceClient, requireDevice } from "../_shared/auth.ts";
import { preflightResponse } from "../_shared/cors.ts";
import {
  ApiError,
  ensureNoError,
  errorResponse,
  ok,
  readJson,
} from "../_shared/envelope.ts";
import { readUuid } from "../_shared/validation.ts";

const FGS_OPEN_SESSION_STATUSES = new Set(["accepted", "active"]);

export interface DeviceSessionStateRow {
  id: string;
  device_id: string;
  child_user_id: string;
  kind: string;
  status: string;
  expires_at: string | null;
  ended_reason: string | null;
}

export interface HandlerDeps {
  db: () => SupabaseClient;
}

export function defaultDeps(): HandlerDeps {
  return {
    db: getServiceClient,
  };
}

export async function handler(
  req: Request,
  deps: HandlerDeps = defaultDeps(),
): Promise<Response> {
  if (req.method === "OPTIONS") return preflightResponse();
  if (req.method !== "POST") {
    return errorResponse(new ApiError("method_not_allowed", "Use POST.", 405));
  }

  try {
    const db = deps.db();
    const device = await requireDevice(req, db);
    const body = await readJson(req);
    const sessionId = readUuid(body.session_id, "session_id");

    const result = await db
      .from("remote_sessions")
      .select(
        "id, device_id, child_user_id, kind, status, expires_at, ended_reason",
      )
      .eq("id", sessionId)
      .maybeSingle();
    ensureNoError(result);

    const row = result.data as DeviceSessionStateRow | null;
    if (!row) {
      throw new ApiError("session_not_found", "The session was not found.", 404);
    }

    if (
      row.device_id !== device.id ||
      row.child_user_id !== device.child_user_id
    ) {
      throw new ApiError(
        "forbidden",
        "This session does not belong to this device.",
        403,
      );
    }

    const sessionOpen = FGS_OPEN_SESSION_STATUSES.has(row.status);
    const payload: Record<string, unknown> = {
      session_id: row.id,
      kind: row.kind,
      status: row.status,
      session_open: sessionOpen,
      expires_at: row.expires_at,
      lease_expires_at: row.status === "active" ? row.expires_at : null,
    };
    if (row.ended_reason) {
      payload.ended_reason = row.ended_reason;
    }

    return ok(payload);
  } catch (error) {
    return errorResponse(error);
  }
}
