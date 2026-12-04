// Focused handler tests for `device-session-state`.
// Run: deno test --allow-read supabase/functions/device-session-state/
import { assert, assertEquals } from "jsr:@std/assert";
import { handler, type HandlerDeps } from "./handler.ts";
import { fakePostgrest, type Row } from "../_shared/fake_postgrest.ts";
import { sha256Hex } from "../_shared/validation.ts";

const CHILD = "22222222-2222-4222-8222-222222222222";
const OTHER_CHILD = "33333333-3333-4333-8333-333333333333";
const FAMILY = "44444444-4444-4444-8444-444444444444";
const DEVICE = "66666666-6666-4666-8666-666666666666";
const OTHER_DEVICE = "77777777-7777-4777-8777-777777777777";
const SESSION = "88888888-8888-4888-8888-888888888888";
const UNKNOWN_SESSION = "99999999-9999-4999-8999-999999999999";
const DEVICE_SECRET = "device-secret-for-tests-123456";
const ACCEPTED_DEADLINE = "2026-12-03T12:02:00.000Z";
const ACTIVE_LEASE = "2026-12-03T12:30:00.000Z";

async function makeDeviceRow(overrides: Row = {}): Promise<Row> {
  return {
    id: DEVICE,
    family_id: FAMILY,
    child_user_id: CHILD,
    secret_hash: await sha256Hex(DEVICE_SECRET),
    status: "active",
    credential_revoked_at: null,
    display_name: "RMX2161",
    policy_version: 1,
    last_seen_at: "2026-12-03T12:00:00.000Z",
    battery_level: 85,
    is_charging: false,
    enforcement_mode: "none",
    ...overrides,
  };
}

function makeSessionRow(overrides: Row = {}): Row {
  return {
    id: SESSION,
    family_id: FAMILY,
    device_id: DEVICE,
    parent_user_id: "11111111-1111-4111-8111-111111111111",
    child_user_id: CHILD,
    kind: "audio",
    status: "active",
    expires_at: ACTIVE_LEASE,
    ended_reason: null,
    session_nonce: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
    ...overrides,
  };
}

function makeRequest(
  body: unknown,
  options: {
    method?: string;
    deviceId?: string | null;
    deviceSecret?: string | null;
    rawBody?: string;
  } = {},
): Request {
  const headers = new Headers({
    "Content-Type": "application/json",
    "Accept": "application/json",
  });
  if (options.deviceId !== null) {
    headers.set("x-device-id", options.deviceId ?? DEVICE);
  }
  if (options.deviceSecret !== null) {
    headers.set("x-device-secret", options.deviceSecret ?? DEVICE_SECRET);
  }
  const method = options.method ?? "POST";
  return new Request("https://example.invalid/functions/v1/device-session-state", {
    method,
    headers,
    body: method === "POST"
      ? (options.rawBody ?? JSON.stringify(body))
      : undefined,
  });
}

function makeDeps(devices: Row[], sessions: Row[]): HandlerDeps {
  const db = fakePostgrest({
    devices,
    remote_sessions: sessions,
  });
  return {
    db: () => db as unknown as ReturnType<HandlerDeps["db"]>,
  };
}

Deno.test("device-session-state: valid active audio and video sessions", async () => {
  for (const kind of ["audio", "video"]) {
    const deps = makeDeps(
      [await makeDeviceRow()],
      [makeSessionRow({ kind, status: "active", expires_at: ACTIVE_LEASE })],
    );
    const res = await handler(makeRequest({ session_id: SESSION }), deps);
    assertEquals(res.status, 200);
    const json = await res.json();
    assertEquals(json.ok, true);
    assertEquals(json.data, {
      session_id: SESSION,
      kind,
      status: "active",
      session_open: true,
      expires_at: ACTIVE_LEASE,
      lease_expires_at: ACTIVE_LEASE,
    });
  }
});

Deno.test("device-session-state: valid accepted audio and video sessions", async () => {
  for (const kind of ["audio", "video"]) {
    const deps = makeDeps(
      [await makeDeviceRow()],
      [makeSessionRow({ kind, status: "accepted", expires_at: ACCEPTED_DEADLINE })],
    );
    const res = await handler(makeRequest({ session_id: SESSION }), deps);
    assertEquals(res.status, 200);
    const json = await res.json();
    assertEquals(json.ok, true);
    assertEquals(json.data, {
      session_id: SESSION,
      kind,
      status: "accepted",
      session_open: true,
      expires_at: ACCEPTED_DEADLINE,
      lease_expires_at: null,
    });
  }
});

Deno.test("device-session-state: ended, expired, and consent-revoked sessions return session_open=false", async () => {
  const cases = [
    { status: "ended", ended_reason: "ended_by_parent" },
    { status: "expired", ended_reason: "expired" },
    { status: "ended", ended_reason: "consent_revoked" },
  ];
  for (const c of cases) {
    const deps = makeDeps(
      [await makeDeviceRow()],
      [makeSessionRow({ status: c.status, ended_reason: c.ended_reason })],
    );
    const res = await handler(makeRequest({ session_id: SESSION }), deps);
    assertEquals(res.status, 200);
    const json = await res.json();
    assertEquals(json.ok, true);
    assertEquals(json.data.session_open, false);
    assertEquals(json.data.status, c.status);
    assertEquals(json.data.ended_reason, c.ended_reason);
    assertEquals(json.data.lease_expires_at, null);
  }
});

Deno.test("device-session-state: unknown, missing, and malformed session_id", async () => {
  const deps = makeDeps([await makeDeviceRow()], [makeSessionRow()]);

  const unknownRes = await handler(makeRequest({ session_id: UNKNOWN_SESSION }), deps);
  assertEquals(unknownRes.status, 404);
  assertEquals((await unknownRes.json()).error.code, "session_not_found");

  const missingRes = await handler(makeRequest({}), deps);
  assertEquals(missingRes.status, 400);
  assertEquals((await missingRes.json()).error.code, "validation_error");

  const badUuidRes = await handler(makeRequest({ session_id: "not-a-uuid" }), deps);
  assertEquals(badUuidRes.status, 400);
  assertEquals((await badUuidRes.json()).error.code, "validation_error");
});

Deno.test("device-session-state: device auth failures fail closed (401/403)", async () => {
  const activeDeps = makeDeps([await makeDeviceRow()], [makeSessionRow()]);

  const noId = await handler(makeRequest({ session_id: SESSION }, { deviceId: null }), activeDeps);
  assertEquals(noId.status, 401);
  assertEquals((await noId.json()).error.code, "device_auth_required");

  const noSecret = await handler(
    makeRequest({ session_id: SESSION }, { deviceSecret: null }),
    activeDeps,
  );
  assertEquals(noSecret.status, 401);
  assertEquals((await noSecret.json()).error.code, "device_auth_required");

  const wrongSecret = await handler(
    makeRequest({ session_id: SESSION }, { deviceSecret: "wrong-secret-00000000000" }),
    activeDeps,
  );
  assertEquals(wrongSecret.status, 401);
  assertEquals((await wrongSecret.json()).error.code, "invalid_device_credentials");

  const revokedDeps = makeDeps(
    [await makeDeviceRow({ status: "revoked", credential_revoked_at: "2026-12-03T11:00:00Z" })],
    [makeSessionRow()],
  );
  const revokedRes = await handler(makeRequest({ session_id: SESSION }), revokedDeps);
  assertEquals(revokedRes.status, 403);
  assertEquals((await revokedRes.json()).error.code, "device_revoked");
});

Deno.test("device-session-state: rejects session belonging to another device or another child", async () => {
  const otherDevDeps = makeDeps(
    [await makeDeviceRow()],
    [makeSessionRow({ device_id: OTHER_DEVICE })],
  );
  const otherDevRes = await handler(makeRequest({ session_id: SESSION }), otherDevDeps);
  assertEquals(otherDevRes.status, 403);
  assertEquals((await otherDevRes.json()).error.code, "forbidden");

  const otherChildDeps = makeDeps(
    [await makeDeviceRow()],
    [makeSessionRow({ child_user_id: OTHER_CHILD })],
  );
  const otherChildRes = await handler(makeRequest({ session_id: SESSION }), otherChildDeps);
  assertEquals(otherChildRes.status, 403);
  assertEquals((await otherChildRes.json()).error.code, "forbidden");
});

Deno.test("device-session-state: OPTIONS, unsupported method, malformed JSON, and minimal fields", async () => {
  const deps = makeDeps([await makeDeviceRow()], [makeSessionRow()]);

  const optRes = await handler(makeRequest({}, { method: "OPTIONS" }), deps);
  assertEquals(optRes.status, 200);
  assert(optRes.headers.has("Access-Control-Allow-Origin"));

  const getRes = await handler(makeRequest({}, { method: "GET" }), deps);
  assertEquals(getRes.status, 405);
  assertEquals((await getRes.json()).error.code, "method_not_allowed");

  const badJsonRes = await handler(makeRequest(null, { rawBody: "{bad" }), deps);
  assertEquals(badJsonRes.status, 400);
  assertEquals((await badJsonRes.json()).error.code, "validation_error");

  const okRes = await handler(makeRequest({ session_id: SESSION }), deps);
  const okJson = await okRes.json();
  const keys = Object.keys(okJson.data).sort();
  assertEquals(keys, [
    "expires_at",
    "kind",
    "lease_expires_at",
    "session_id",
    "session_open",
    "status",
  ]);
  assertEquals("session_nonce" in okJson.data, false);
  assertEquals("sdp" in okJson.data, false);
  assertEquals("ice_servers" in okJson.data, false);
});
