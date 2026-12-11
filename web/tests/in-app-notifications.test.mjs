import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  countMyUnreadNotifications, listMyNotificationPage,
  markMyNotificationRead, markMyVisibleNotificationsRead, mergeNotificationPageRows,
  notificationDestination, safeNotificationPath, subscribeToMyNotificationChanges,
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
const applicationId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const createdAt = "2026-09-25T12:00:00Z";
const row = {
  notification_id: notificationId, event_type: "private_message",
  source_message_id: messageId, campaign_id: campaignId, deal_id: dealId,
  target_path: `/deals/${dealId}/messages`, created_at: createdAt, read_at: null,
};

test("private deal notices retain the exact message and notice IDs only for the matching thread", async () => {
  const brandPath = `/brand/inbox/${dealId}?workspace=${workspaceId}`;
  const query = `messageNotice=${notificationId}&message=${messageId}`;
  assert.equal(notificationDestination(row, "creator"), `${row.target_path}?${query}`);
  assert.equal(notificationDestination({ ...row, target_path: brandPath }, "brand"), `${brandPath}&${query}`);
  assert.equal(notificationDestination({ ...row, target_path: brandPath }, "creator"), brandPath);
  const mismatch = { ...row, deal_id: secondId };
  assert.equal(notificationDestination(mismatch, "creator"), row.target_path);
  await assert.rejects(listMyNotificationPage({
    rpc: async () => ({ data: [mismatch], error: null }),
  }, "creator"));
});

test("completion dispute notifications route only the proper role and the exact deal to the case", async () => {
  const creatorPath = `/deals/${dealId}/messages`;
  const brandPath = `/brand/inbox/${dealId}?workspace=${workspaceId}`;
  const list = (role, notification) => listMyNotificationPage({
    rpc: async () => ({ data: [notification], error: null }),
  }, role);
  const filed = { ...row, event_type: "completion_disputed", target_path: creatorPath };
  const response = { ...row, event_type: "dispute_response_received", target_path: brandPath };
  const outreach = { ...row, event_type: "campaign_outreach_response", target_path: brandPath };
  assert.deepEqual((await list("creator", filed)).notifications, [filed]);
  assert.deepEqual((await list("brand", response)).notifications, [response]);
  assert.deepEqual((await listMyNotificationPage({
    rpc: async () => ({ data: [response, outreach], error: null }),
  }, "brand")).notifications, [response, outreach]);
  for (const [role, path] of [["creator", creatorPath], ["brand", brandPath]]) {
    const resolution = { ...row, event_type: "dispute_resolved", target_path: path };
    assert.deepEqual((await list(role, resolution)).notifications, [resolution]);
    const destination = role === "creator" ? `/deals/${dealId}` : brandPath;
    const separator = role === "creator" ? "?" : "&";
    assert.equal(notificationDestination(resolution, role), `${destination}${separator}dispute=${notificationId}#deal-completion-dispute`);
    await assert.rejects(list(role, { ...resolution, deal_id: secondId }));
  }
  await assert.rejects(list("brand", { ...filed, target_path: brandPath }));
  await assert.rejects(list("creator", { ...response, target_path: creatorPath }));
  await assert.rejects(list("creator", { ...outreach, target_path: creatorPath }));
  await assert.rejects(list("brand", { ...outreach, deal_id: secondId }));
});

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

test("notification refresh removes absent rows and preserves a locally confirmed read", () => {
  const readAt = "2026-10-20T15:30:00Z";
  const olderNotification = { ...row, notification_id: secondId };
  const merged = mergeNotificationPageRows(
    [{ ...row, read_at: readAt }, olderNotification],
    [row],
  );

  assert.deepEqual(merged, [{ ...row, read_at: readAt }]);
  assert.deepEqual(mergeNotificationPageRows(
    [{ ...row, read_at: readAt }], [{ ...row, read_at: createdAt }],
  ), [{ ...row, read_at: createdAt }]);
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
  const withdrawnTarget =
    `/brand/campaigns/${campaignId}/applicants/${applicationId}?workspace=${workspaceId}`;
  const withdrawalRow = { ...row, event_type: "application_withdrawn",
    source_message_id: applicationId, deal_id: null, target_path: withdrawnTarget };
  assert.equal((await listMyNotificationPage({ rpc: async () => ({
    data: [withdrawalRow], error: null,
  }) }, "brand")).notifications[0].event_type, "application_withdrawn");
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [withdrawalRow], error: null,
  }) }, "creator"), /not confirmed/);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...withdrawalRow, target_path: applicantPath }], error: null,
  }) }, "brand"), /not confirmed/);
  const passedTarget = `/board/campaigns/${campaignId}?version=3`;
  const passedRow = { ...row, event_type: "application_passed",
    source_message_id: applicationId, deal_id: null,
    target_path: passedTarget };
  assert.equal(safeNotificationPath(passedTarget, "creator"), true);
  assert.equal(safeNotificationPath(passedTarget, "brand"), false);
  assert.equal((await listMyNotificationPage({ rpc: async () => ({
    data: [passedRow], error: null,
  }) }, "creator")).notifications[0].event_type, "application_passed");
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [passedRow], error: null,
  }) }, "brand"), /not confirmed/);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...passedRow, target_path: passedTarget.replace(campaignId, secondId) }], error: null,
  }) }, "creator"), /not confirmed/);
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

test("support replies open only the exact private case for either account role", async () => {
  const target = `/app/support?ticket=${secondId}`;
  const supportRow = {
    ...row, event_type: "support_ticket_reply", campaign_id: null,
    deal_id: null, target_path: target,
  };
  assert.equal(safeNotificationPath(target, "creator"), true);
  assert.equal(safeNotificationPath(target, "brand"), true);
  assert.deepEqual((await listMyNotificationPage({ rpc: async () => ({
    data: [supportRow], error: null,
  }) }, "creator")).notifications[0], supportRow);
  assert.deepEqual((await listMyNotificationPage({ rpc: async () => ({
    data: [supportRow], error: null,
  }) }, "brand")).notifications[0], supportRow);
  for (const malformed of [
    "/app/support",
    `/app/support?ticket=${secondId}&next=https://example.com`,
    `/app/support?ticket=${messageId}`.replace(messageId, "not-a-uuid"),
    `/app/support/${secondId}`,
  ]) {
    await assert.rejects(listMyNotificationPage({ rpc: async () => ({
      data: [{ ...supportRow, target_path: malformed }], error: null,
    }) }, "creator"), /not confirmed/);
  }
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...supportRow, campaign_id: campaignId }], error: null,
  }) }, "creator"), /not confirmed/);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...supportRow, deal_id: dealId }], error: null,
  }) }, "brand"), /not confirmed/);
});

test("under-review application notices open only the Creator campaign detail", async () => {
  const target = `/board/campaigns/${campaignId}?version=3`;
  const reviewRow = {
    ...row, event_type: "application_under_review",
    source_message_id: applicationId, deal_id: null, target_path: target,
  };
  assert.equal(safeNotificationPath(target, "creator"), true);
  assert.equal(safeNotificationPath(target, "brand"), false);
  assert.deepEqual((await listMyNotificationPage({ rpc: async () => ({
    data: [reviewRow], error: null,
  }) }, "creator")).notifications[0], reviewRow);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [reviewRow], error: null,
  }) }, "brand"), /not confirmed/);
  for (const malformed of [
    `/board/campaigns/${secondId}?version=3`,
    `/board/campaigns/${campaignId}?version=0`,
    `/board/campaigns/${campaignId}?version=3&next=https://example.com`,
  ]) {
    await assert.rejects(listMyNotificationPage({ rpc: async () => ({
      data: [{ ...reviewRow, target_path: malformed }], error: null,
    }) }, "creator"), /not confirmed/);
  }
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...reviewRow, deal_id: dealId }], error: null,
  }) }, "creator"), /not confirmed/);
});

test("completion notices open only the matching Brand deal review", async () => {
  const target = `/brand/inbox/${dealId}?workspace=${workspaceId}`;
  const completionRow = {
    ...row, event_type: "completion_submitted", target_path: target,
  };
  assert.equal(safeNotificationPath(target, "brand"), true);
  assert.equal(safeNotificationPath(target, "creator"), false);
  assert.deepEqual((await listMyNotificationPage({ rpc: async () => ({
    data: [completionRow], error: null,
  }) }, "brand")).notifications[0], completionRow);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [completionRow], error: null,
  }) }, "creator"), /not confirmed/);
  for (const malformed of [
    `/brand/inbox/${secondId}?workspace=${workspaceId}`,
    `/brand/inbox/${dealId}?workspace=${workspaceId}&next=https://example.com`,
    `/deals/${dealId}/room`,
  ]) {
    await assert.rejects(listMyNotificationPage({ rpc: async () => ({
      data: [{ ...completionRow, target_path: malformed }], error: null,
    }) }, "brand"), /not confirmed/);
  }
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...completionRow, campaign_id: null }], error: null,
  }) }, "brand"), /not confirmed/);
});

test("approved completion notices open only the matching Creator deal conversation", async () => {
  const target = `/deals/${dealId}/messages`;
  const completionRow = {
    ...row, event_type: "completion_approved", target_path: target,
  };
  assert.equal(notificationDestination(completionRow, "creator"),
    `${target}?completionNotice=${notificationId}&completionRequest=${messageId}`);
  assert.equal(safeNotificationPath(target, "creator"), true);
  assert.equal(safeNotificationPath(target, "brand"), false);
  assert.deepEqual((await listMyNotificationPage({ rpc: async () => ({
    data: [completionRow], error: null,
  }) }, "creator")).notifications[0], completionRow);
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [completionRow], error: null,
  }) }, "brand"), /not confirmed/);
  for (const malformed of [
    `/deals/${secondId}/messages`,
    `/deals/${dealId}/messages?next=https://example.com`,
    `/brand/inbox/${dealId}?workspace=${workspaceId}`,
  ]) {
    await assert.rejects(listMyNotificationPage({ rpc: async () => ({
      data: [{ ...completionRow, target_path: malformed }], error: null,
    }) }, "creator"), /not confirmed/);
  }
  await assert.rejects(listMyNotificationPage({ rpc: async () => ({
    data: [{ ...completionRow, campaign_id: null }], error: null,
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

test("loaded notification batch reads are deduplicated, bounded, and partially retryable", async () => {
  const ids = [notificationId, secondId, messageId, campaignId, dealId, workspaceId];
  let active = 0;
  let peakActive = 0;
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    if (name === "mark_my_in_app_notifications_read") return { data: null, error: { code: "PGRST202" } };
    active++;
    peakActive = Math.max(peakActive, active);
    await new Promise((resolve) => setTimeout(resolve, 3));
    active--;
    if (args.p_notification_id === campaignId) {
      return { data: null, error: new Error("temporary failure") };
    }
    return { data: createdAt, error: null };
  } };

  const result = await markMyVisibleNotificationsRead(client, "creator", [ids[0], ids[0], ...ids.slice(1)]);
  assert.deepEqual(result, {
    read: ids.filter((id) => id !== campaignId).map((notificationId) => ({
      notificationId, readAt: createdAt,
    })),
    failed: [campaignId],
  });
  assert.equal(calls.length, ids.length + 1);
  assert.ok(calls.slice(1).every((call) => call.name === "mark_my_in_app_notification_read"));
  assert.ok(calls.slice(1).every((call) => ids.includes(call.args.p_notification_id)));
  assert.ok(peakActive > 1 && peakActive <= 4);

  let invalidCalls = 0;
  await assert.rejects(markMyVisibleNotificationsRead({
    rpc: async () => { invalidCalls++; return { data: createdAt, error: null }; },
  }, "creator", [notificationId, "invalid"]), /Invalid notification ID/);
  assert.equal(invalidCalls, 0);
  assert.deepEqual(await markMyVisibleNotificationsRead(client, "creator", []), { read: [], failed: [] });
});

test("batch notification reads validate role-bound receipts and leave omissions retryable", async () => {
  const ids = [notificationId, secondId, messageId];
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({name, args});
    return {data: [{notification_id: ids[1], read_at: createdAt}, {notification_id: ids[0], read_at: createdAt}], error: null};
  } };
  assert.deepEqual(await markMyVisibleNotificationsRead(client, "brand", [ids[0], ids[0].toUpperCase(), ...ids.slice(1)]), {
    read: ids.slice(0, 2).map((notificationId) => ({notificationId, readAt: createdAt})), failed: [ids[2]],
  });
  assert.deepEqual(calls, [{name:"mark_my_in_app_notifications_read", args:{p_role:"brand", p_notification_ids:ids}}]);
  const invalid = {rpc: async () => ({data:[{notification_id:campaignId, read_at:createdAt}], error:null})};
  assert.deepEqual(await markMyVisibleNotificationsRead(invalid, "creator", ids), {read:[], failed:ids});
  const denied = {rpc: async () => ({data:null, error:{code:"42501"}})};
  assert.deepEqual(await markMyVisibleNotificationsRead(denied, "creator", ids), {read:[], failed:ids});
});

test("notification batches are capped at 100 and retain confirmed earlier receipts", async () => {
  const ids = Array.from({length:101}, (_, i) => `00000000-0000-4000-8000-${i.toString(16).padStart(12, "0")}`);
  const sizes = [];
  const client = {rpc: async (_name, args) => {
    sizes.push(args.p_notification_ids.length);
    return sizes.length === 1
      ? {data:args.p_notification_ids.map((notification_id) => ({notification_id, read_at:createdAt})),error:null}
      : {data:null,error:{code:"57014"}};
  }};
  const result = await markMyVisibleNotificationsRead(client,"creator",ids);
  assert.deepEqual(sizes,[100,1]);
  assert.equal(result.read.length,100);
  assert.deepEqual(result.failed,[ids[100]]);
});

test("an account change stops subsequent loaded-notification batches", async () => {
  const ids = Array.from({length:101}, (_, i) => `00000000-0000-4000-8000-${i.toString(16).padStart(12, "0")}`);
  let current = true;
  let calls = 0;
  const client = {rpc: async (_name, args) => {
    calls++;
    current = false;
    return {data:args.p_notification_ids.map((notification_id) => ({notification_id, read_at:createdAt})),error:null};
  }};
  const result = await markMyVisibleNotificationsRead(client, "creator", ids, () => current);
  assert.equal(calls, 1);
  assert.equal(result.read.length, 100);
  assert.deepEqual(result.failed, [ids[100]]);
});

test("an account change stops undispatched legacy notification reads", async () => {
  const ids = [notificationId, secondId, messageId, campaignId, dealId];
  let current = true;
  let singleCalls = 0;
  const client = {rpc: async (name) => {
    if (name === "mark_my_in_app_notifications_read") return {data:null,error:{code:"PGRST202"}};
    singleCalls++;
    current = false;
    return {data:createdAt,error:null};
  }};
  const result = await markMyVisibleNotificationsRead(client, "creator", ids, () => current);
  assert.equal(singleCalls, 1);
  assert.equal(result.read.length, 1);
  assert.deepEqual(result.failed, ids.slice(1));
});

test("live notification invalidations use the private owner topic and contain no client data", async () => {
  const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const calls = [];
  let onBroadcast;
  let onStatus;
  let initialSubscriptionRefreshes = 0;
  const channel = {
    on(type, filter, callback) {
      calls.push({ type, filter });
      onBroadcast = callback;
      return this;
    },
    subscribe(callback) { onStatus = callback; return this; },
  };
  const client = {
    channel(topic, options) { calls.push({ topic, options }); return channel; },
    removeChannel(value) { calls.push({ removed: value === channel }); return Promise.resolve("ok"); },
  };
  let changes = 0;
  let reconnects = 0;
  const unsubscribe = subscribeToMyNotificationChanges(
    client, userId.toUpperCase(), () => { changes++; }, () => { reconnects++; },
    () => { initialSubscriptionRefreshes++; },
  );
  assert.deepEqual(calls.slice(0, 1), [{
    topic: `user:${userId}:notifications`, options: { config: { private: true } },
  }]);
  assert.deepEqual(calls[1], {
    type: "broadcast", filter: { event: "creator_friend_access_changed" },
  });
  assert.deepEqual(calls[2], {
    type: "broadcast", filter: { event: "notifications_changed" },
  });
  onBroadcast({ payload: {} });
  assert.equal(changes, 1);
  onStatus("SUBSCRIBED");
  assert.equal(initialSubscriptionRefreshes, 1);
  onStatus("CHANNEL_ERROR");
  onStatus("SUBSCRIBED");
  assert.equal(reconnects, 1);
  assert.equal(initialSubscriptionRefreshes, 1);
  unsubscribe();
  unsubscribe();
  await Promise.resolve();
  await Promise.resolve();
  assert.equal(calls.filter((call) => call.removed).length, 1);
  onBroadcast({ payload: {} });
  onStatus("SUBSCRIBED");
  assert.equal(changes, 1);
  assert.equal(reconnects, 1);
  assert.equal(initialSubscriptionRefreshes, 1);
  assert.throws(() => subscribeToMyNotificationChanges(client, "not-a-user", () => {}), /owner/);
});

test("Friend access invalidations reach only active interested listeners", async () => {
  const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const handlers = new Map();
  const channel = {
    on(_type, filter, callback) { handlers.set(filter.event, callback); return this; },
    subscribe() { return this; },
  };
  const client = { channel: () => channel, removeChannel: () => Promise.resolve("ok") };
  let notifications = 0;
  let accessChanges = 0;
  const stopFeed = subscribeToMyNotificationChanges(client, userId, () => { notifications++; });
  const stopFriend = subscribeToMyNotificationChanges(client, userId, () => { notifications++; },
    undefined, undefined, () => { accessChanges++; });
  handlers.get("creator_friend_access_changed")({ payload: {} });
  assert.equal(accessChanges, 1);
  assert.equal(notifications, 0);
  stopFriend();
  handlers.get("creator_friend_access_changed")({ payload: {} });
  assert.equal(accessChanges, 1);
  handlers.get("notifications_changed")({ payload: {} });
  assert.equal(notifications, 1);
  stopFeed();
});

test("notification subscribers share a channel and an in-flight removal cannot drop a new subscriber", async () => {
  const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  let finishRemoval;
  const channels = [];
  const client = {
    channel() {
      const channel = {
        on(_type, _filter, callback) { this.broadcast = callback; return this; },
        subscribe(callback) { this.status = callback; return this; },
      };
      channels.push(channel);
      return channel;
    },
    removeChannel() { return new Promise((resolve) => { finishRemoval = resolve; }); },
  };
  let first = 0;
  let second = 0;
  let third = 0;
  const stopFirst = subscribeToMyNotificationChanges(client, userId, () => { first++; });
  const stopSecond = subscribeToMyNotificationChanges(client, userId, () => { second++; });
  assert.equal(channels.length, 1);
  channels[0].status("SUBSCRIBED");
  stopFirst();
  channels[0].broadcast();
  assert.equal(first, 0);
  assert.equal(second, 1);
  stopSecond();
  await Promise.resolve();
  await Promise.resolve();
  const stopThird = subscribeToMyNotificationChanges(client, userId, () => { third++; });
  channels[0].broadcast();
  assert.equal(third, 0);
  finishRemoval("ok");
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(channels.length, 2);
  channels[1].status("SUBSCRIBED");
  channels[1].broadcast();
  assert.equal(third, 1);
  stopThird();
});

test("a failed channel removal is retried before the topic is subscribed again", async () => {
  const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  const channels = [];
  let registered;
  let removals = 0;
  const client = {
    channel() {
      if (registered) return registered;
      registered = {
        on(_type, _filter, callback) { this.broadcast = callback; return this; },
        subscribe(callback) { this.status = callback; return this; },
      };
      channels.push(registered);
      return registered;
    },
    getChannels() { return registered ? [registered] : []; },
    async removeChannel(channel) {
      removals++;
      if (removals === 1) return "error";
      if (registered === channel) registered = null;
      return "ok";
    },
  };
  let changes = 0;
  const stopFirst = subscribeToMyNotificationChanges(client, userId, () => {});
  channels[0].status("SUBSCRIBED");
  stopFirst();
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(removals, 1);
  const stopSecond = subscribeToMyNotificationChanges(client, userId, () => { changes++; });
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(removals, 2);
  assert.equal(channels.length, 2);
  channels[0].broadcast();
  channels[1].broadcast();
  assert.equal(changes, 1);
  stopSecond();
});

test("a pending subscriber survives a rejected channel removal", async () => {
  const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  let finishFirst;
  let registered;
  let removals = 0;
  const client = {
    channel() {
      return registered ??= {
        on() { return this; },
        subscribe(callback) { this.status = callback; return this; },
      };
    },
    getChannels() { return registered ? [registered] : []; },
    removeChannel() {
      removals++;
      if (removals === 1) return new Promise((_resolve, reject) => { finishFirst = reject; });
      registered = null;
      return Promise.resolve("ok");
    },
  };
  const stopFirst = subscribeToMyNotificationChanges(client, userId, () => {});
  const retired = registered;
  stopFirst();
  await Promise.resolve();
  await Promise.resolve();
  let subscribed = 0;
  const stopSecond = subscribeToMyNotificationChanges(client, userId, () => {},
    undefined, () => { subscribed++; });
  finishFirst(new Error("leave failed"));
  await new Promise((resolve) => setTimeout(resolve, 2100));
  assert.equal(removals, 2);
  assert.notEqual(registered, retired);
  registered.status("SUBSCRIBED");
  assert.equal(subscribed, 1);
  stopSecond();
});

test("a timed-out leave that already removed the topic does not block a new listener", async () => {
  const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  let registered;
  let finishRemoval;
  let removals = 0;
  let creations = 0;
  const client = {
    channel() {
      if (registered) return registered;
      creations++;
      return registered = {
        on() { return this; },
        subscribe(callback) { this.status = callback; return this; },
      };
    },
    getChannels() { return registered ? [registered] : []; },
    removeChannel() {
      removals++;
      if (removals === 1) return new Promise((resolve) => { finishRemoval = resolve; });
      registered = null;
      return Promise.resolve("ok");
    },
  };
  const stopFirst = subscribeToMyNotificationChanges(client, userId, () => {});
  stopFirst();
  await Promise.resolve();
  await Promise.resolve();
  let subscribed = 0;
  const stopSecond = subscribeToMyNotificationChanges(client, userId, () => {},
    undefined, () => { subscribed++; });
  registered = null; // The SDK's close handler removed the topic before timeout resolved.
  finishRemoval("timed out");
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(removals, 1);
  assert.equal(creations, 2);
  registered.status("SUBSCRIBED");
  assert.equal(subscribed, 1);
  stopSecond();
});

test("late notification subscribers refresh once and a cancelled subscriber stays quiet", async () => {
  const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  let status;
  const channel = {
    on() { return this; },
    subscribe(callback) { status = callback; return this; },
  };
  const client = { channel: () => channel, removeChannel: () => Promise.resolve("ok") };
  let lateInitial = 0;
  let lateReconnect = 0;
  let cancelledInitial = 0;
  const stopFirst = subscribeToMyNotificationChanges(client, userId, () => {});
  status("SUBSCRIBED");
  const stopLate = subscribeToMyNotificationChanges(client, userId, () => {},
    () => { lateReconnect++; }, () => { lateInitial++; });
  const stopCancelled = subscribeToMyNotificationChanges(client, userId, () => {},
    undefined, () => { cancelledInitial++; });
  stopCancelled();
  await Promise.resolve();
  assert.equal(lateInitial, 1);
  assert.equal(cancelledInitial, 0);
  status("CHANNEL_ERROR");
  status("SUBSCRIBED");
  assert.equal(lateReconnect, 1);
  stopFirst();
  stopLate();
});

test("a listener joining during an interruption waits for its first successful subscription", async () => {
  const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  let status;
  const channel = {
    on() { return this; },
    subscribe(callback) { status = callback; return this; },
  };
  const client = { channel: () => channel, removeChannel: () => Promise.resolve("ok") };
  let existingReconnects = 0;
  let initial = 0;
  let reconnects = 0;
  const stopExisting = subscribeToMyNotificationChanges(client, userId, () => {},
    () => { existingReconnects++; });
  status("SUBSCRIBED");
  status("CHANNEL_ERROR");
  const stopLate = subscribeToMyNotificationChanges(client, userId, () => {},
    () => { reconnects++; }, () => { initial++; });
  await Promise.resolve();
  assert.equal(initial, 0);
  status("SUBSCRIBED");
  assert.equal(existingReconnects, 1);
  assert.equal(initial, 1);
  assert.equal(reconnects, 0);
  status("TIMED_OUT");
  status("SUBSCRIBED");
  assert.equal(reconnects, 1);
  let racedInitial = 0;
  let racedReconnect = 0;
  const stopRaced = subscribeToMyNotificationChanges(client, userId, () => {},
    () => { racedReconnect++; }, () => { racedInitial++; });
  status("CHANNEL_ERROR");
  status("SUBSCRIBED");
  await Promise.resolve();
  assert.equal(racedInitial, 1);
  assert.equal(racedReconnect, 0);
  stopExisting();
  stopLate();
  stopRaced();
});

test("Creator and Brand notification routes pass only the authenticated owner to the live feed", () => {
  const creatorRoute = readFileSync(new URL("../src/app/notifications/page.tsx", import.meta.url), "utf8");
  const brandRoute = readFileSync(new URL("../src/app/brand/notifications/page.tsx", import.meta.url), "utf8");
  const feed = readFileSync(new URL("../src/components/notification-feed.tsx", import.meta.url), "utf8");
  assert.match(creatorRoute, /userId=\{data\.user\.id\}/);
  assert.match(brandRoute, /userId=\{data\.user\.id\}/);
  assert.match(feed, /subscribeToMyNotificationChanges\(\s*client, userId, scheduleRefresh, scheduleRefresh/);
  assert.match(feed, /addEventListener\("focus", scheduleRefresh\)/);
  assert.match(feed, /addEventListener\("pageshow", scheduleRefresh\)/);
  assert.match(feed, /addEventListener\("online", scheduleRefresh\)/);
  assert.match(feed, /visibilitychange/);
  assert.match(feed, /document\.visibilityState !== "visible"/);
  assert.match(feed, /client\.auth\.onAuthStateChange/);
  assert.match(feed, /session\?\.user\.id\.toLowerCase\(\) !== userId\.toLowerCase\(\)/);
  assert.match(feed, /authSubscription\.unsubscribe\(\)/);
  assert.match(feed, /window\.removeEventListener\("online", scheduleRefresh\)/);
  assert.match(feed, /Showing the last loaded list/);
});
