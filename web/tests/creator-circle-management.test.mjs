import assert from "node:assert/strict";
import test from "node:test";
import { circleManagementError, commitCircleManagement, listCircleJoinRequests } from "../src/lib/supabase/creator-circle-management.ts";

const id = (n) => `f0300000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const receipt = "get_my_creator_circle_management_receipt";
const update = "update_creator_circle_invite_policy_version_web";
const action = {
  operation: "invites", version: 8, requestId: id(1), circleId: id(2), current: "members", next: "managers_only",
};

test("stale Circle updates and missing web migrations stop without a legacy write", async () => {
  for (const error of [
    { code: "P0001", message: "creator_circle_invite_policy_changed" },
    { code: "PGRST202", message: "function not found" },
  ]) {
    const calls = [];
    const client = { rpc: async (name) => { calls.push(name); return { data: null, error }; } };
    await assert.rejects(commitCircleManagement(client, action, false), (cause) => cause === error);
    assert.deepEqual(calls, [update]);
    assert.ok(circleManagementError(error));
  }
  assert.equal(circleManagementError({ code: "P0001", message: "unrelated" }), null);
});

test("invite-policy retry reconciles the same committed version without a second write", async () => {
  const calls = [];
  let read = 0;
  const client = { rpc: async (name, args) => {
    calls.push([name, args]);
    return name === update ? { data: null, error: { code: "", message: "Lost response" } }
      : { data: read++ === 0 ? [] : [{ operation: "update_invite_policy", version: 9 }], error: null };
  } };
  assert.equal(await commitCircleManagement(client, action, false), false);
  assert.equal(await commitCircleManagement(client, action, true), true);
  assert.deepEqual(calls, [
    [update, { p_circle_id: id(2), p_expected_version: 8, p_expected_invite_policy: "members",
      p_invite_policy: "managers_only", p_request_id: id(1) }],
    [receipt, { p_circle_id: id(2), p_request_id: id(1) }],
    [receipt, { p_circle_id: id(2), p_request_id: id(1) }],
  ]);
});

test("Circle request listing preserves page boundaries and validates versions", async () => {
  const rows = Array.from({ length: 21 }, (_, index) => ({
    profile_id: id(index + 1), display_name: "Disposable applicant", handle: "synthetic",
    membership_version: 2, requested_at: "2026-11-25T19:42:19.512349+00:00",
    rank_name: "Featured", mutual_friend_count: 2,
  }));
  const client = { rpc: async () => ({ data: rows, error: null }) };
  const page = await listCircleJoinRequests(client, id(2));
  assert.equal(page.rows.length, 20);
  assert.deepEqual(page.next, { profile_id: id(20), requested_at: rows[19].requested_at });
  rows[4].membership_version = 0;
  await assert.rejects(listCircleJoinRequests(client, id(2)));
});
