import assert from "node:assert/strict";
import { test } from "node:test";
import {
  CreatorCircleActionSession,
  getCreatorCircleAccess,
  listCreatorCircleMembers,
  listCreatorCircles,
  listCreatorCircleMessages,
} from "../src/lib/supabase/creator-circles.ts";

const circleId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const channelId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const requestId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";

function fakeClient(responses) {
  const calls = [];
  return {
    calls,
    rpc: async (...args) => {
      calls.push(args);
      return responses.shift() ?? { data: null, error: null };
    },
  };
}

test("uncertain Circle actions retry with the same request ID", async () => {
  const client = fakeClient([
    { data: null, error: new Error("connection reset") },
    { data: circleId, error: null },
  ]);
  const session = new CreatorCircleActionSession(client, () => requestId);
  const command = {
    operation: "create", name: "Shop Creators", focus: "shop", otherFocus: null,
    purpose: "Share practical product tips.", visibility: "private", invitePolicy: "managers_only",
  };
  await assert.rejects(session.run(command), /connection reset/);
  assert.equal(session.hasPendingResult, true);
  assert.deepEqual(await session.retryPending(), { circleId });
  assert.equal(session.hasPendingResult, false);
  assert.equal(client.calls.length, 2);
  assert.equal(client.calls[0][1].p_request_id, requestId);
  assert.equal(client.calls[1][1].p_request_id, requestId);
});

test("definitive authorization failures clear the pending action", async () => {
  const client = fakeClient([{ data: null, error: { code: "42501", message: "rank gate" } }]);
  const session = new CreatorCircleActionSession(client, () => requestId);
  await assert.rejects(session.run({ operation: "join", circleId }),
    (error) => error.code === "42501" && error.message === "rank gate");
  assert.equal(session.hasPendingResult, false);
  await assert.rejects(session.retryPending(), /no Circle action/);
});

test("invalid commands fail locally before an RPC or retry receipt is created", async () => {
  const client = fakeClient([]);
  const session = new CreatorCircleActionSession(client, () => requestId);
  await assert.rejects(session.run({
    operation: "create", name: "Bad", focus: "other", otherFocus: " ",
    purpose: "purpose", visibility: "public", invitePolicy: "managers_only",
  }), /circle name, focus, and purpose/);
  assert.equal(session.hasPendingResult, false);
  assert.equal(client.calls.length, 0);
});

test("Circle access requires a consistent server milestone snapshot", async () => {
  const client = fakeClient([{
    data: [{ milestones_completed: 2, milestones_total: 8, join_unlocked: true,
      create_unlocked: false, configuration_available: true }], error: null,
  }]);
  assert.deepEqual(await getCreatorCircleAccess(client), {
    milestones_completed: 2, milestones_total: 8, join_unlocked: true,
    create_unlocked: false, configuration_available: true,
  });
  assert.equal(client.calls[0][0], "get_my_creator_circle_access");
  await assert.rejects(getCreatorCircleAccess(fakeClient([{
    data: [{ milestones_completed: 9, milestones_total: 8, join_unlocked: true,
      create_unlocked: false, configuration_available: true }], error: null,
  }])), /not confirmed/);
});

test("Circle directory and message readers reject inconsistent privacy or redaction data", async () => {
  await assert.rejects(listCreatorCircles(fakeClient([{
    data: [{ circle_id: circleId, name: "Private room", focus: "shop", other_focus: null,
      purpose: "purpose", visibility: "private", invite_policy: "managers_only",
      member_count: 1, my_state: null, my_role: null, can_join: true }], error: null,
  }])), /not confirmed/);
  await assert.rejects(listCreatorCircleMessages(fakeClient([{
    data: [{ message_id: "dddddddd-dddd-4ddd-8ddd-dddddddddddd", profile_id: circleId,
      handle: "creator", display_name: "Creator", avatar_path: null,
      body: "visible content", sent_at: "2026-09-26T00:00:00Z", version: 2, is_redacted: true }],
    error: null,
  }]), circleId, channelId), /not confirmed/);
});

test("member management loads every Circle member within its server capacity", async () => {
  const member = {
    profile_id: circleId, handle: "creator", display_name: "Creator", avatar_path: null,
    role: "member", joined_at: "2026-09-26T00:00:00Z",
  };
  const client = fakeClient([{ data: Array.from({ length: 500 }, () => member), error: null }]);
  assert.equal((await listCreatorCircleMembers(client, circleId)).length, 500);
  assert.equal(client.calls[0][1].p_limit, 500);
  await assert.rejects(listCreatorCircleMembers(fakeClient([{
    data: Array.from({ length: 501 }, () => member), error: null,
  }]), circleId), /not confirmed/);
});
