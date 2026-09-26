import assert from "node:assert/strict";
import test from "node:test";
import {
  countMyUnreadNotifications, listMyNotificationPage,
  markMyNotificationRead, safeNotificationPath,
} from "../src/lib/supabase/in-app-notifications.ts";

const notificationId = "11111111-1111-4111-8111-111111111111";
const messageId = "22222222-2222-4222-8222-222222222222";
const campaignId = "33333333-3333-4333-8333-333333333333";
const dealId = "44444444-4444-4444-8444-444444444444";
const secondId = "55555555-5555-4555-8555-555555555555";
const workspaceId = "66666666-6666-4666-8666-666666666666";
const deliverableId = "77777777-7777-4777-8777-777777777777";
const friendProfileId = "88888888-8888-4888-8888-888888888888";
const circleInvitationId = "99999999-9999-4999-8999-999999999999";
const createdAt = "2026-09-25T12:00:00Z";
const row = {
  notification_id: notificationId, event_type: "private_message",
  source_message_id: messageId, campaign_id: campaignId, deal_id: dealId,
  target_path: `/deals/${dealId}/messages`, created_at: createdAt, read_at: null,
};

test("notification page is role-scoped, capped, and cursor-paginated", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [row, { ...row, notification_id: secondId }], error: null };
  } };
  const page = await listMyNotificationPage(client, "creator", { limit: 1 });
  assert.deepEqual(page.notifications, [row]);
  assert.deepEqual(page.nextCursor, { createdAt, notificationId });
  assert.deepEqual(calls[0], {
    name: "list_my_in_app_notifications_for_role",
    args: { p_role: "creator", p_before_at: null, p_before_id: null, p_limit: 2 },
  });
  await listMyNotificationPage(client, "creator", { before: page.nextCursor });
  assert.deepEqual(calls[1].args, {
    p_role: "creator", p_before_at: createdAt,
    p_before_id: notificationId, p_limit: 21,
  });
});

test("notification reader rejects unsafe paths and malformed results", async () => {
  assert.equal(safeNotificationPath(`/deals/${dealId}/room`, "creator"), true);
  const acceptClient = { rpc: async () => ({
    data: [{ ...row, event_type: "application_accepted",
      source_message_id: dealId, target_path: `/deals/${dealId}/room` }],
    error: null,
  }) };
  assert.equal((await listMyNotificationPage(acceptClient, "creator"))
    .notifications[0].event_type, "application_accepted");
  await assert.rejects(listMyNotificationPage(acceptClient, "brand"), /not confirmed/);
  assert.equal(safeNotificationPath(
    `/brand/inbox/room/${campaignId}?workspace=${workspaceId}`, "brand"
  ), true);
  const applicantPath =
    `/brand/campaigns/${campaignId}/applicants/${messageId}?workspace=${workspaceId}`;
  assert.equal(safeNotificationPath(applicantPath, "brand"), true);
  const newApplicantClient = { rpc: async () => ({ data: [{ ...row,
    event_type: "new_application", deal_id: null,
    target_path: applicantPath }], error: null }) };
  assert.equal((await listMyNotificationPage(newApplicantClient, "brand"))
    .notifications[0].event_type, "new_application");
  await assert.rejects(listMyNotificationPage(newApplicantClient, "creator"), /not confirmed/);
  newApplicantClient.rpc = async () => ({ data: [{ ...row,
    event_type: "new_application", deal_id: null,
    target_path: applicantPath.replace(messageId, secondId) }], error: null });
  await assert.rejects(listMyNotificationPage(newApplicantClient, "brand"), /not confirmed/);
  assert.equal(safeNotificationPath("//example.com", "creator"), false);
  assert.equal(safeNotificationPath(`/deals/${dealId}/messages`, "brand"), false);
  const client = { rpc: async () => ({
    data: [{ ...row, target_path: "//example.com" }], error: null,
  }) };
  await assert.rejects(listMyNotificationPage(client, "creator"), /not confirmed/);
  await assert.rejects(listMyNotificationPage(client, "creator", { limit: 50 }), /Invalid/);
});

test("deliverable notifications route only to the exact role-scoped item", async () => {
  const creatorRow = {
    ...row, event_type: "revision_requested",
    target_path: `/deals/${dealId}#deliverable-${deliverableId}`,
  };
  const brandRow = {
    ...row, event_type: "deliverable_submitted",
    target_path: `/brand/inbox/${dealId}?workspace=${workspaceId}#deliverable-${deliverableId}`,
  };
  assert.equal(safeNotificationPath(creatorRow.target_path, "creator"), true);
  assert.equal(safeNotificationPath(brandRow.target_path, "brand"), true);
  assert.equal((await listMyNotificationPage({ rpc: async () => ({
    data: [creatorRow], error: null,
  }) }, "creator")).notifications[0].event_type, "revision_requested");
  assert.equal((await listMyNotificationPage({ rpc: async () => ({
    data: [{ ...brandRow, event_type: "deliverable_approved",
      target_path: `/deals/${dealId}#deliverable-${deliverableId}` }], error: null,
  }) }, "creator")).notifications[0].event_type, "deliverable_approved");
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [creatorRow], error: null,
  }) }, "brand"), /not confirmed/);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [brandRow], error: null,
  }) }, "creator"), /not confirmed/);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...brandRow, target_path: brandRow.target_path.replace(
      dealId, secondId
    ) }], error: null,
  }) }, "brand"), /not confirmed/);
});

test("friend message notifications accept only private Creator conversation paths", async () => {
  const target = `/app/creator/community/friends/${friendProfileId}/messages`;
  const friendRow = {
    ...row, event_type: "creator_friend_message", campaign_id: null,
    deal_id: null, target_path: target,
  };
  assert.equal(safeNotificationPath(target, "creator"), true);
  assert.equal(safeNotificationPath(target, "brand"), false);
  assert.equal((await listMyNotificationPage({ rpc: async () => ({
    data: [friendRow], error: null,
  }) }, "creator")).notifications[0].target_path, target);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...friendRow, target_path: target + "?next=https://example.com" }], error: null,
  }) }, "creator"), /not confirmed/);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...friendRow, campaign_id: campaignId }], error: null,
  }) }, "creator"), /not confirmed/);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [friendRow], error: null,
  }) }, "brand"), /not confirmed/);
});

test("Circle invite notifications accept only the exact pending invitation target", async () => {
  const target = `/app/creator/community?circleInvite=${circleInvitationId}`;
  const circleRow = {
    ...row, event_type: "circle_invite", source_message_id: circleInvitationId,
    campaign_id: null, deal_id: null, target_path: target,
  };
  assert.equal(safeNotificationPath(target, "creator"), true);
  assert.equal(safeNotificationPath(target, "brand"), false);
  assert.equal((await listMyNotificationPage({ rpc: async () => ({
    data: [circleRow], error: null,
  }) }, "creator")).notifications[0].target_path, target);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...circleRow, source_message_id: secondId }], error: null,
  }) }, "creator"), /not confirmed/);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [circleRow], error: null,
  }) }, "brand"), /not confirmed/);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...circleRow, target_path: target + "&next=https://example.com" }], error: null,
  }) }, "creator"), /not confirmed/);
});

test("unread count and mark-read require authoritative server values", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: name.startsWith("count") ? 3 : createdAt, error: null };
  } };
  assert.equal(await countMyUnreadNotifications(client, "brand"), 3);
  assert.equal(await markMyNotificationRead(client, notificationId), createdAt);
  assert.deepEqual(calls, [
    { name: "count_my_unread_in_app_notifications_for_role",
      args: { p_role: "brand" } },
    { name: "mark_my_in_app_notification_read",
      args: { p_notification_id: notificationId } },
  ]);
  await assert.rejects(markMyNotificationRead(client, "bad"), /Invalid/);
  await assert.rejects(countMyUnreadNotifications({
    rpc: async () => ({ data: -1, error: null }),
  }, "creator"), /not confirmed/);
});
