import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { exportJWK, generateKeyPair, SignJWT } from "npm:jose@5";
import { ApiError } from "./envelope.ts";
import { requireUser, verifyFirebaseUser } from "./auth.ts";
import { FakePostgrest } from "./fake_postgrest.ts";

const PROJECT_ID = "parent-control-prod";
const ISSUER = `https://securetoken.google.com/${PROJECT_ID}`;

async function makeKeyAndJwks(kid = "test-kid-1") {
  const { publicKey, privateKey } = await generateKeyPair("RS256");
  const jwk = await exportJWK(publicKey);
  jwk.kid = kid;
  jwk.alg = "RS256";
  jwk.use = "sig";
  return {
    privateKey,
    jwks: (_header: unknown, _token: unknown) => Promise.resolve(jwk),
  };
}

function nowSeconds(): number {
  return Math.floor(Date.now() / 1000);
}

Deno.test("verifyFirebaseUser accepts valid RS256 Firebase token with role claim", async () => {
  const { privateKey, jwks } = await makeKeyAndJwks();
  const iat = nowSeconds() - 10;
  const token = await new SignJWT({
    email: "parent2@yopmail.com",
    email_verified: true,
    role: "authenticated",
    name: "ParentQA2",
  })
    .setProtectedHeader({ alg: "RS256", kid: "test-kid-1" })
    .setIssuer(ISSUER)
    .setAudience(PROJECT_ID)
    .setSubject("P96mslfarLbX227d9Q4ZfsR5Vy72")
    .setIssuedAt(iat)
    .setExpirationTime(iat + 3600)
    .sign(privateKey);

  const user = await verifyFirebaseUser(token, jwks, PROJECT_ID);
  assertEquals(user?.id, "P96mslfarLbX227d9Q4ZfsR5Vy72");
  assertEquals(user?.email, "parent2@yopmail.com");
  assertEquals(user?.app_metadata?.provider, "firebase");
  assertEquals(user?.app_metadata?.firebase_role, "authenticated");
});

Deno.test("verifyFirebaseUser rejects invalid RS256 signature", async () => {
  const keyA = await makeKeyAndJwks("kid-a");
  const keyB = await makeKeyAndJwks("kid-a");
  const iat = nowSeconds() - 10;
  const token = await new SignJWT({ email_verified: true })
    .setProtectedHeader({ alg: "RS256", kid: "kid-a" })
    .setIssuer(ISSUER)
    .setAudience(PROJECT_ID)
    .setSubject("P96mslfarLbX227d9Q4ZfsR5Vy72")
    .setIssuedAt(iat)
    .setExpirationTime(iat + 3600)
    .sign(keyA.privateKey);

  const user = await verifyFirebaseUser(token, keyB.jwks, PROJECT_ID);
  assertEquals(user, null);
});

Deno.test("verifyFirebaseUser rejects wrong issuer, wrong audience, and expired token", async () => {
  const { privateKey, jwks } = await makeKeyAndJwks();
  const iat = nowSeconds() - 10;

  const wrongIssuer = await new SignJWT({ email_verified: true })
    .setProtectedHeader({ alg: "RS256", kid: "test-kid-1" })
    .setIssuer("https://securetoken.google.com/other-project")
    .setAudience(PROJECT_ID)
    .setSubject("uid-123")
    .setIssuedAt(iat)
    .setExpirationTime(iat + 3600)
    .sign(privateKey);
  assertEquals(await verifyFirebaseUser(wrongIssuer, jwks, PROJECT_ID), null);

  const wrongAud = await new SignJWT({ email_verified: true })
    .setProtectedHeader({ alg: "RS256", kid: "test-kid-1" })
    .setIssuer(ISSUER)
    .setAudience("other-project")
    .setSubject("uid-123")
    .setIssuedAt(iat)
    .setExpirationTime(iat + 3600)
    .sign(privateKey);
  assertEquals(await verifyFirebaseUser(wrongAud, jwks, PROJECT_ID), null);

  const expired = await new SignJWT({ email_verified: true })
    .setProtectedHeader({ alg: "RS256", kid: "test-kid-1" })
    .setIssuer(ISSUER)
    .setAudience(PROJECT_ID)
    .setSubject("uid-123")
    .setIssuedAt(iat - 7200)
    .setExpirationTime(iat - 3600)
    .sign(privateKey);
  assertEquals(await verifyFirebaseUser(expired, jwks, PROJECT_ID), null);
});

Deno.test("verifyFirebaseUser rejects missing/oversized sub and missing iat", async () => {
  const { privateKey, jwks } = await makeKeyAndJwks();
  const iat = nowSeconds() - 10;

  const missingSub = await new SignJWT({ email_verified: true })
    .setProtectedHeader({ alg: "RS256", kid: "test-kid-1" })
    .setIssuer(ISSUER)
    .setAudience(PROJECT_ID)
    .setIssuedAt(iat)
    .setExpirationTime(iat + 3600)
    .sign(privateKey);
  assertEquals(await verifyFirebaseUser(missingSub, jwks, PROJECT_ID), null);

  const oversizedSub = await new SignJWT({ email_verified: true })
    .setProtectedHeader({ alg: "RS256", kid: "test-kid-1" })
    .setIssuer(ISSUER)
    .setAudience(PROJECT_ID)
    .setSubject("x".repeat(129))
    .setIssuedAt(iat)
    .setExpirationTime(iat + 3600)
    .sign(privateKey);
  assertEquals(await verifyFirebaseUser(oversizedSub, jwks, PROJECT_ID), null);

  const missingIat = await new SignJWT({ email_verified: true })
    .setProtectedHeader({ alg: "RS256", kid: "test-kid-1" })
    .setIssuer(ISSUER)
    .setAudience(PROJECT_ID)
    .setSubject("uid-123")
    .setExpirationTime(iat + 3600)
    .sign(privateKey);
  assertEquals(await verifyFirebaseUser(missingIat, jwks, PROJECT_ID), null);
});

Deno.test("requireUser rejects unverified Supabase user before any profile mutation", async () => {
  const db = new FakePostgrest({ profiles: [] }).setUser({
    id: "P96mslfarLbX227d9Q4ZfsR5Vy72",
    email: "parent2@yopmail.com",
    email_confirmed_at: null,
    app_metadata: { provider: "firebase" },
    user_metadata: { display_name: "ParentQA2" },
  });

  const req = new Request("https://example.test/functions/v1/auth-bootstrap", {
    method: "POST",
    headers: { authorization: "Bearer test-token-with-sufficient-length" },
  });

  await assertRejects(
    () =>
      // deno-lint-ignore no-explicit-any
      requireUser(req, db as any, {
        requireVerifiedEmail: true,
        allowBootstrapProfile: true,
      }),
    ApiError,
    "Confirm your email address before continuing.",
  );

  assertEquals(db.rows.profiles.length, 0);
});

Deno.test("requireUser resolves firebase_uid to internal UUID and rejects missing/duplicate mappings", async () => {
  const internalUuid = "11111111-1111-4111-8111-111111111111";
  const firebaseUid = "P96mslfarLbX227d9Q4ZfsR5Vy72";

  const dbValid = new FakePostgrest({
    profiles: [
      {
        id: internalUuid,
        firebase_uid: firebaseUid,
        role: "parent",
        display_name: "ParentQA2",
      },
    ],
  }).setUser({
    id: firebaseUid,
    email: "parent2@yopmail.com",
    email_confirmed_at: "2026-12-09T00:00:00Z",
    app_metadata: { provider: "firebase" },
  });
  const req = new Request("https://example.test/functions/v1/auth-bootstrap", {
    method: "POST",
    headers: { authorization: "Bearer test-token-with-sufficient-length" },
  });

  // deno-lint-ignore no-explicit-any
  const ctx = await requireUser(req, dbValid as any, { requireVerifiedEmail: true });
  assertEquals(ctx.user.id, internalUuid);
  assertEquals(ctx.profile.id, internalUuid);
  assertEquals(ctx.profile.role, "parent");

  const dbMissing = new FakePostgrest({ profiles: [] }).setUser({
    id: firebaseUid,
    email: "parent2@yopmail.com",
    email_confirmed_at: "2026-12-09T00:00:00Z",
    app_metadata: { provider: "firebase" },
  });
  await assertRejects(
    // deno-lint-ignore no-explicit-any
    () => requireUser(req, dbMissing as any, { requireVerifiedEmail: true }),
    ApiError,
    "The account profile is not ready yet.",
  );

  const dbDup = new FakePostgrest({
    profiles: [
      { id: internalUuid, firebase_uid: firebaseUid, role: "parent", display_name: "A" },
      { id: "22222222-2222-4222-8222-222222222222", firebase_uid: firebaseUid, role: "child", display_name: "B" },
    ],
  }).setUser({
    id: firebaseUid,
    email: "parent2@yopmail.com",
    email_confirmed_at: "2026-12-09T00:00:00Z",
    app_metadata: { provider: "firebase" },
  });
  await assertRejects(
    // deno-lint-ignore no-explicit-any
    () => requireUser(req, dbDup as any, { requireVerifiedEmail: true }),
    ApiError,
    "Multiple profiles matched this identity.",
  );
});
