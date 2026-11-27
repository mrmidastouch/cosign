import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import test from "node:test";
import { readCreatorCircleDestination } from "../src/lib/creator-circle-destination.ts";
import { listMyNotificationPage, notificationDestination } from "../src/lib/supabase/in-app-notifications.ts";

const id = (suffix) => `0a000000-0000-4000-8000-${String(suffix).padStart(12, "0")}`;
const campaign = id(1);
const deal = id(2);
const workspace = id(3);
const source = id(4);
const circle = id(5);
const channel = id(6);
const notice = id(7);
const creatorChat = `/deals/${deal}/messages`;
const creatorRoom = `/deals/${deal}/room`;
const brandChat = `/brand/inbox/${deal}?workspace=${workspace}`;
const brandRoom = `/brand/inbox/room/${campaign}?workspace=${workspace}`;
const applicant = `/brand/campaigns/${campaign}/applicants/${source}?workspace=${workspace}`;
const community = "/app/creator/community";
const circleRoom = `${community}?circle=${circle}`;
const mention = `${circleRoom}&channel=${channel}&message=${source}`;
const wallet = "/app/creator/office/wallet";

// The paths and source ties are copied from the actual database writers.
const fixtures = [
  ["private_message", "creator", creatorChat, campaign, deal],
  ["private_message", "brand", brandChat, campaign, deal],
  ["campaign_announcement", "creator", creatorRoom, campaign, deal],
  ["campaign_room_message", "creator", creatorRoom, campaign, deal],
  ["campaign_room_message", "brand", brandRoom, campaign, null],
  ["application_accepted", "creator", creatorRoom, campaign, deal, deal],
  ["new_application", "brand", applicant, campaign, null],
  ["deliverable_submitted", "brand", `${brandChat}#deliverable-${id(8)}`, campaign, deal],
  ["revision_requested", "creator", `/deals/${deal}#deliverable-${id(8)}`, campaign, deal],
  ["deliverable_approved", "creator", `/deals/${deal}#deliverable-${id(8)}`, campaign, deal],
  ["creator_friend_message", "creator", `${community}/friends/${id(8)}/messages`, null, null],
  ["circle_invite", "creator", `${community}?circleInvite=${source}`, null, null],
  ["campaign_outreach_response", "brand", brandChat, campaign, deal],
  ["brand_outreach", "creator", "/deals", campaign, deal],
  ["application_under_review", "creator", `/board/campaigns/${campaign}?version=2`, campaign, null],
  ["completion_submitted", "brand", brandChat, campaign, deal],
  ["support_ticket_reply", "creator", `/app/support?ticket=${id(8)}`, null, null],
  ["support_ticket_reply", "brand", `/app/support?ticket=${id(8)}`, null, null],
  ["application_withdrawn", "brand", applicant, campaign, null],
  ["application_passed", "creator", `/board/campaigns/${campaign}?version=2`, campaign, null],
  ["completion_approved", "creator", creatorChat, campaign, deal],
  ["friend_request", "creator", `${community}?friendBucket=incoming&connection=${id(8)}&event=${source}`, null, null],
  ["friend_accepted", "creator", `${community}?friendBucket=friends&connection=${id(8)}&event=${source}`, null, null],
  ["circle_mention", "creator", mention, null, null],
  ["circle_join_request", "creator", circleRoom, null, null],
  ["circle_join_approved", "creator", circleRoom, null, null],
  ["circle_join_declined", "creator", community, null, null],
  ["contract_for_review", "creator", `/deals/${deal}#deal-agreement`, campaign, deal],
  ["campaign_post_linked", "brand", brandChat, campaign, deal],
  ["creator_payout_paid", "creator", wallet, null, null],
  ["creator_payout_failed", "creator", wallet, null, null],
  ["payment_available", "creator", wallet, null, null],
  ["creator_contract_signed", "brand", `/brand/contracts?workspace=${workspace}&deal=${deal}`, campaign, deal],
  ["campaign_due_soon", "creator", `/deals/${deal}`, campaign, deal, deal],
  ["campaign_deadline", "brand", `/brand/campaigns/${campaign}/applicants?workspace=${workspace}`, campaign, null, campaign],
  ["completion_disputed", "creator", creatorChat, campaign, deal],
  ["dispute_response_received", "brand", brandChat, campaign, deal],
  ["dispute_resolved", "creator", creatorChat, campaign, deal],
  ["dispute_resolved", "brand", brandChat, campaign, deal],
  ["contract_withdrawn_prestart", "creator", creatorChat, campaign, deal, deal],
];

function row([event_type, , target_path, campaign_id, deal_id, source_message_id = source], index = 7) {
  return { notification_id: id(index), event_type, target_path, campaign_id, deal_id, source_message_id,
    created_at: "2026-11-25T15:00:00Z", read_at: null };
}
const page = (role, data, options = {}) => listMyNotificationPage({
  rpc: async () => ({ data, error: null }),
}, role, options);

test("both mixed web pages accept every event registered by the current backend", async () => {
  const migrations = new URL("../../supabase/migrations/", import.meta.url);
  const constraint = /add constraint in_app_notifications_event_type_check check \(event_type in \(([\s\S]*?)\)\)/;
  const files = readdirSync(migrations).filter((name) => name.endsWith(".sql")).sort().reverse();
  let current;
  for (const name of files) {
    current = readFileSync(new URL(name, migrations), "utf8").match(constraint)?.[1];
    if (current) break;
  }
  assert.ok(current, "Backend notification constraint is available.");
  const eventTypes = [...current.matchAll(/'([^']+)'/g)].map(([, event]) => event).sort();
  assert.deepEqual([...new Set(fixtures.map(([event]) => event))].sort(), eventTypes);
  for (const role of ["creator", "brand"]) {
    const rows = fixtures.flatMap((fixture, index) => fixture[1] === role ? [row(fixture, index + 10)] : []);
    assert.deepEqual((await page(role, rows, { limit: 40 })).notifications, rows);
  }
});

test("new destinations preserve the exact Circle or deal with no additional wallet parameters", async () => {
  const mentionRow = row(fixtures.find(([event]) => event === "circle_mention"));
  const requestRow = row(fixtures.find(([event]) => event === "circle_join_request"));
  const declined = row(fixtures.find(([event]) => event === "circle_join_declined"));
  const linked = row(fixtures.find(([event]) => event === "campaign_post_linked"));
  assert.equal(notificationDestination(mentionRow, "creator"), `${mention}&notice=${notice}`);
  assert.equal(notificationDestination(requestRow, "creator"), `${circleRoom}&notice=${notice}`);
  assert.equal(notificationDestination(declined, "creator"), `${community}?section=circles`);
  assert.equal(notificationDestination(linked, "brand"), `${brandChat}&postNotice=${notice}#brand-post-links-${deal}`);
  await assert.rejects(page("creator", [{ ...mentionRow, source_message_id: id(9) }]));
  await assert.rejects(page("creator", [{ ...requestRow, campaign_id: campaign }]));
  await assert.rejects(page("brand", [mentionRow]));
  await assert.rejects(page("creator", [linked]));
  await assert.rejects(page("brand", [{ ...linked, deal_id: id(9) }]));
  const balance = row(fixtures.find(([event]) => event === "payment_available"));
  assert.equal(notificationDestination(balance, "creator"), `${wallet}?notice=${notice}`);
  await assert.rejects(page("creator", [{ ...balance, target_path: `${wallet}?owner=${id(9)}` }]));
  await assert.rejects(page("brand", [balance]));
});

test("Creator Friend message notices retain the exact notification and message IDs", () => {
  const target = `${community}/friends/${id(8)}/messages`;
  const friendNotice = row(fixtures.find(([event]) => event === "creator_friend_message"));
  assert.equal(friendNotice.target_path, target);
  assert.equal(notificationDestination(friendNotice, "creator"),
    `${target}?messageNotice=${notice}&message=${source}`);
  assert.equal(notificationDestination({ ...friendNotice, notification_id: "invalid" }, "creator"), target);
});

test("partial Circle parameters and repeated IDs fail closed", () => {
  assert.deepEqual(readCreatorCircleDestination({ circle, channel, message: source, notice }), {
    circleId: circle, notice: { kind: "mention", id: notice, channelId: channel, messageId: source },
  });
  assert.deepEqual(readCreatorCircleDestination({ circle, notice }), {
    circleId: circle, notice: { kind: "join_request", id: notice },
  });
  assert.equal(readCreatorCircleDestination({ circle: [circle, id(9)], notice }), null);
  assert.equal(readCreatorCircleDestination({ circle, channel, notice }), null);
  assert.equal(readCreatorCircleDestination({ circle, channel, message: source }), null);
});
