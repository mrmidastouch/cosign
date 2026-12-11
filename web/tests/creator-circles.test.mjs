import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { circleInvitationTargetStatus } from "../src/lib/circle-invitation-target.ts";
import {
  CreatorCircleActionSession,
  getCreatorCircleAccess,
  listCreatorCircleMembers,
  listCreatorCircles,
  listCreatorCircleMessages,
  listJoinedCreatorCircles,
  searchPublicCreatorCircles,
} from "../src/lib/supabase/creator-circles.ts";

const circleId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const channelId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const requestId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";

test("Circle interactive controls meet the 44-pixel touch target minimum", () => {
  const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
  const selectors = [
    ".circle-card__actions .community-primary, .circle-card__actions .community-secondary",
    ".circle-channel-tabs button",
    ".circle-load-older",
    ".circle-message__actions > summary",
    ".circle-add-channel > summary",
    ".circle-member-actions button",
  ];

  for (const selector of selectors) {
    const rule = css.split("\n").find((line) => line.startsWith(`${selector} {`));
    assert.ok(rule, `missing Circle control style for ${selector}`);
    assert.match(rule, /min-height:\s*44px/, `${selector} must remain at least 44px high`);
  }
});

test("join and invitation cards identify the active Circle action while it is pending", () => {
  const component = readFileSync(
    new URL("../src/components/community/creator-circles.tsx", import.meta.url), "utf8",
  );
  const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");

  assert.match(component, /const isPendingJoin = \(circleId: string\) => busy[\s\S]*?pendingCommand\.circleId === circleId/);
  assert.match(component, /const isPendingInvitationAction = \(invitationId: string, action: "accept" \| "decline"\) => busy[\s\S]*?pendingCommand\.action === action/);
  assert.match(component, /aria-busy=\{busy && pendingCommand\?\.operation === "respond_invite"[\s\S]*?pendingCommand\.invitationId === invite\.invitation_id\}/);
  assert.match(component, /aria-busy=\{isPendingJoin\(circle\.circle_id\)\}/);
  assert.match(component, /\? "Checking…" : "Accepting…"/);
  assert.match(component, /\? "Checking…" : "Declining…"/);
  assert.match(component, /\? "Checking…" : "Requesting…"/);
  assert.match(component, /Checking whether you joined \$\{circle\.name\}/);
  assert.match(css, /^\.circle-card\[aria-busy="true"\] \{ border-color: #7052cb; \}$/m);
  assert.match(css, /^\.community-page \.circle-card\[aria-busy="true"\] \{ border-color: var\(--community-accent\); \}$/m);
});

test("Circle invitation targets distinguish unavailable, stale, loading, and valid links", () => {
  const invitationId = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";
  const base = {
    invitationId, communityReady: true, circlesReady: true, loadState: "ready",
    invitationIds: [invitationId.toUpperCase()],
  };
  assert.equal(circleInvitationTargetStatus({ ...base, communityReady: false }), "unavailable");
  assert.equal(circleInvitationTargetStatus({ ...base, circlesReady: false }), "unavailable");
  assert.equal(circleInvitationTargetStatus({ ...base, loadState: "loading" }), "loading");
  assert.equal(circleInvitationTargetStatus({ ...base, loadState: "error" }), "unknown");
  assert.equal(circleInvitationTargetStatus(base), "available");
  assert.equal(circleInvitationTargetStatus({ ...base, invitationIds: [] }), "unavailable");
  assert.equal(circleInvitationTargetStatus({ ...base, invitationId: null }), "none");
});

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

test("public Circle name search rejects private rows even when they are visible in the owner's directory", async () => {
  const circle = { circle_id: circleId, name: "Shop Circle", focus: "shop", other_focus: null,
    purpose: "purpose", visibility: "public", invite_policy: "managers_only",
    member_count: 1, my_state: "requested", my_role: null, can_join: false };
  const privateCircle = { ...circle, visibility: "private", my_state: "member", my_role: "owner" };
  const client = fakeClient([{ data: [circle], error: null }, { data: [privateCircle], error: null }]);
  assert.deepEqual(await searchPublicCreatorCircles(client, "  ShOp  "), [circle]);
  await assert.rejects(searchPublicCreatorCircles(client, "shop"), /not confirmed/);
  await assert.rejects(searchPublicCreatorCircles(client, "a"), /between 2 and 48/);
  assert.deepEqual(client.calls, [
    ["search_creator_circles", { p_query: "ShOp", p_limit: 50 }],
    ["search_creator_circles", { p_query: "shop", p_limit: 50 }],
  ]);
});

test("joined Circles preserve exact pagination and reject a pending or unowned membership", async () => {
  const rows = Array.from({ length: 21 }, (_, index) => ({
    circle_id: `aaaaaaaa-aaaa-4aaa-8aaa-${String(index + 1).padStart(12, "0")}`,
    name: "Private room", focus: "shop", other_focus: null, purpose: "purpose", visibility: "private",
    invite_policy: "managers_only", member_count: 1, my_state: "member", my_role: "owner", can_join: false,
    joined_at: "2026-11-25T19:42:19.512349+00:00", state: index === 19 ? "closed" : "active",
  }));
  const client = fakeClient([{ data: rows, error: null }, { data: [{ ...rows[20], my_state: "requested" }], error: null }]);
  const page = await listJoinedCreatorCircles(client);
  assert.equal(page.rows.at(-1).state, "closed");
  assert.equal(page.rows.length, 20);
  assert.deepEqual(page.next, { circle_id: rows[19].circle_id, joined_at: rows[19].joined_at });
  await assert.rejects(listJoinedCreatorCircles(client, page.next), /not confirmed/);
  assert.deepEqual(client.calls[1][1], { p_before_at: rows[19].joined_at, p_before_id: rows[19].circle_id, p_limit: 21 });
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

test("Circle message history uses a validated before cursor to load older messages", async () => {
  const messages = Array.from({ length: 50 }, (_, index) => ({
    message_id: `dddddddd-dddd-4ddd-8ddd-${String(index + 1).padStart(12, "0")}`,
    profile_id: circleId, handle: "creator", display_name: "Creator", avatar_path: null,
    body: "Message " + index, sent_at: new Date(Date.UTC(2026, 8, 26, 0, 49 - index)).toISOString(),
    version: 1, is_redacted: false,
  }));
  const client = fakeClient([{ data: messages, error: null }]);
  const page = await listCreatorCircleMessages(client, circleId, channelId);
  assert.equal(page.messages.length, 50);
  assert.deepEqual(page.nextCursor, {
    sentAt: messages[49].sent_at, messageId: messages[49].message_id,
  });
  assert.equal(client.calls[0][1].p_limit, 50);
  assert.equal(client.calls[0][1].p_before_id, null);
  await assert.rejects(listCreatorCircleMessages(client, circleId, channelId, {
    sentAt: messages[0].sent_at, messageId: "bad-id",
  }), /cursor/);
  assert.equal(client.calls.length, 1);
  await assert.rejects(listCreatorCircleMessages(fakeClient([{ data: [messages[0], messages[0]], error: null }]), circleId, channelId), /not confirmed/);
  await assert.rejects(listCreatorCircleMessages(fakeClient([{ data: [messages[1], messages[0]], error: null }]), circleId, channelId), /not confirmed/);
  await assert.rejects(listCreatorCircleMessages(fakeClient([{ data: [messages[49]], error: null }]), circleId, channelId, page.nextCursor), /not confirmed/);
});
