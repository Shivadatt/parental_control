import { assertEquals } from "jsr:@std/assert@1";
import { FakePostgrest } from "../_shared/fake_postgrest.ts";
import { handleAccountRequest } from "./deletion.ts";

Deno.test("delete_account resolves firebase_uid to internal UUID and skips GoTrue deleteUser", async () => {
  const internalUuid = "11111111-1111-4111-8111-111111111111";
  const firebaseUid = "P96mslfarLbX227d9Q4ZfsR5Vy72";

  const db = new FakePostgrest({
    profiles: [
      {
        id: internalUuid,
        firebase_uid: firebaseUid,
        role: "parent",
        display_name: "ParentQA2",
      },
    ],
    family_members: [],
    families: [],
    audit_logs: [],
  }).setUser({
    id: firebaseUid,
    email: "parent2@yopmail.com",
    email_confirmed_at: "2026-12-09T00:00:00Z",
    app_metadata: { provider: "firebase" },
  });

  const req = new Request("https://example.test/functions/v1/account", {
    method: "POST",
    headers: {
      authorization: "Bearer test-token-with-sufficient-length",
      "content-type": "application/json",
    },
    body: JSON.stringify({
      action: "delete_account",
      confirm: "DELETE",
      email: "parent2@yopmail.com",
    }),
  });

  // deno-lint-ignore no-explicit-any
  const res = await handleAccountRequest(req, { db: db as any });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.ok, true);
  assertEquals(body.data.deleted, true);
  assertEquals(body.data.auth_deleted, false);
  assertEquals(
    body.data.external_auth_deletion,
    "requires_firebase_admin_workflow",
  );
  assertEquals(db.rows.profiles.length, 0);

  const adminDeleteCalls = db.log.filter(
    (entry) =>
      entry.payload &&
      typeof entry.payload === "object" &&
      (entry.payload as Record<string, unknown>).action === "deleteUser",
  );
  assertEquals(adminDeleteCalls.length, 0);
});
