// Focused security & authorization tests for `remote-session` handler.
// Run: deno test --allow-read supabase/functions/remote-session/
import { assertEquals } from "jsr:@std/assert";
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import { handler } from "./handler.ts";
import { fakePostgrest, type Row } from "../_shared/fake_postgrest.ts";

const PARENT = "11111111-1111-4111-8111-111111111111";
const OTHER_PARENT = "99999999-9999-4999-8999-999999999999";
const CHILD = "22222222-2222-4222-8222-222222222222";
const OTHER_CHILD = "33333333-3333-4333-8333-333333333333";
const FAMILY = "44444444-4444-4444-8444-444444444444";
const DEVICE = "66666666-6666-4666-8666-666666666666";
const OTHER_DEVICE = "77777777-7777-4777-8777-777777777777";
const SESSION = "88888888-8888-4888-8888-888888888888";

function makeFakeDb(
  authUserId: string | null,
  role: "parent" | "child" = "child",
): SupabaseClient {
  const fake = fakePostgrest({
    profiles: [
      { id: PARENT, role: "parent", display_name: "Parent" },
      { id: OTHER_PARENT, role: "parent", display_name: "Other Parent" },
      { id: CHILD, role: "child", display_name: "Child" },
      { id: OTHER_CHILD, role: "child", display_name: "Other Child" },
    ],
    families: [{ id: FAMILY, deleted_at: null }],
    family_members: [
      { family_id: FAMILY, user_id: PARENT, role: "parent", status: "active" },
      { family_id: FAMILY, user_id: CHILD, role: "child", status: "active" },
    ],
    devices: [
      {
        id: DEVICE,
        family_id: FAMILY,
        child_user_id: CHILD,
        status: "active",
        display_name: "RMX2161",
      },
      {
        id: OTHER_DEVICE,
        family_id: FAMILY,
        child_user_id: OTHER_CHILD,
        status: "active",
        display_name: "Other Phone",
      },
    ],
    remote_sessions: [
      {
        id: SESSION,
        family_id: FAMILY,
        device_id: DEVICE,
        parent_user_id: PARENT,
        child_user_id: CHILD,
        kind: "video",
        status: "active",
        requested_at: "2026-12-16T10:00:00.000Z",
        accepted_at: "2026-12-16T10:00:01.000Z",
        started_at: "2026-12-16T10:00:05.000Z",
        ended_at: null,
        expires_at: "2026-12-16T10:30:00.000Z",
        ended_reason: null,
        consent_recorded: true,
        session_nonce: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
      },
    ],
    audit_logs: [],
  }).setRpc("upsert_device_consent", ({ args }) => ({
    data: {
      device_id: args.p_device_id,
      kind: args.p_kind,
      enabled: args.p_enabled,
      version: 2,
    },
  }));

  if (authUserId) {
    fake.setUser({
      id: authUserId,
      email: `${role}@example.com`,
      email_confirmed_at: "2026-12-16T00:00:00.000Z",
    });
  }
  return fake.asDb()();
}

function makeReq(
  body: unknown,
  token: string | null = "token-for-tests-000000000000",
): Request {
  const headers: Record<string, string> = { "Content-Type": "application/json" };
  if (token) headers["Authorization"] = `Bearer ${token}`;
  return new Request("https://example.test/remote-session", {
    method: "POST",
    headers,
    body: JSON.stringify(body),
  });
}

Deno.test("FN06.03-39: Child calling end directly is rejected with 403 parent_only", async () => {
  const res = await handler(
    makeReq({ action: "end", session_id: SESSION }),
    () => makeFakeDb(CHILD, "child"),
    { sessionSelect: "*" },
  );
  assertEquals(res.status, 403);
  const json = await res.json();
  assertEquals(json.error.code, "parent_only");
});

Deno.test("FN06.03-40: Child calling child_stop_sharing directly is rejected with 403 parent_only", async () => {
  const res = await handler(
    makeReq({ action: "child_stop_sharing", session_id: SESSION }),
    () => makeFakeDb(CHILD, "child"),
  );
  assertEquals(res.status, 403);
  const json = await res.json();
  assertEquals(json.error.code, "parent_only");
});

Deno.test("FN06.03A-42/43: Child can call set_consent(enabled=false) for own audio and video consent", async () => {
  for (const kind of ["audio", "video"]) {
    const res = await handler(
      makeReq({ action: "set_consent", device_id: DEVICE, kind, enabled: false }),
      () => makeFakeDb(CHILD, "child"),
    );
    assertEquals(res.status, 200);
    const json = await res.json();
    assertEquals(json.data.kind, kind);
    assertEquals(json.data.enabled, false);
  }
});

Deno.test("FN06.03A-44: Child cannot modify another device's consent", async () => {
  const res = await handler(
    makeReq({ action: "set_consent", device_id: OTHER_DEVICE, kind: "audio", enabled: false }),
    () => makeFakeDb(CHILD, "child"),
  );
  assertEquals(res.status, 403);
  const json = await res.json();
  assertEquals(json.error.code, "forbidden");
});

Deno.test("FN06.03-42: Alternate unknown action is rejected with 400 unknown_action", async () => {
  const res = await handler(
    makeReq({ action: "stop_monitoring_now", session_id: SESSION }),
    () => makeFakeDb(CHILD, "child"),
  );
  assertEquals(res.status, 400);
  const json = await res.json();
  assertEquals(json.error.code, "unknown_action");
});

Deno.test("FN06.03-43: Unauthenticated user is rejected with 401", async () => {
  const res = await handler(
    makeReq({ action: "end", session_id: SESSION }, null),
    () => makeFakeDb(null, "child"),
  );
  assertEquals(res.status, 401);
});

Deno.test("FN06.03-44: Different family parent calling end is rejected with 403 parent_only", async () => {
  const res = await handler(
    makeReq({ action: "end", session_id: SESSION }),
    () => makeFakeDb(OTHER_PARENT, "parent"),
    { sessionSelect: "*" },
  );
  assertEquals(res.status, 403);
  const json = await res.json();
  assertEquals(json.error.code, "parent_only");
});

Deno.test("FN06.03-47: Parent owner calling end succeeds with status ended", async () => {
  const res = await handler(
    makeReq({ action: "end", session_id: SESSION }),
    () => makeFakeDb(PARENT, "parent"),
    { sessionSelect: "*" },
  );
  const json = await res.json();
  assertEquals(res.status, 200, JSON.stringify(json));
  assertEquals(json.data.status, "ended");
  assertEquals(json.data.ended_reason, "ended_by_parent");
});

Deno.test("Parent owner calling set_consent(enabled=false) succeeds", async () => {
  const res = await handler(
    makeReq({ action: "set_consent", device_id: DEVICE, kind: "video", enabled: false }),
    () => makeFakeDb(PARENT, "parent"),
  );
  assertEquals(res.status, 200);
  const json = await res.json();
  assertEquals(json.data.enabled, false);
});
