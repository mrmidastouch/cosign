import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const [conversation, notifications, broadcastMigration, messageNotifications,
  campaignRoom] = await Promise.all([
  readFile(new URL("../src/components/deals/deal-conversation.tsx", import.meta.url), "utf8"),
  readFile(new URL("../src/lib/supabase/in-app-notifications.ts", import.meta.url), "utf8"),
  readFile(new URL("../../supabase/migrations/20261021000200_in_app_notification_realtime_broadcast.sql", import.meta.url), "utf8"),
  readFile(new URL("../../supabase/migrations/20260925193000_in_app_message_notifications.sql", import.meta.url), "utf8"),
  readFile(new URL("../src/components/campaign-room.tsx", import.meta.url), "utf8"),
]);
const invalidations = await readFile(new URL(
  "../src/lib/supabase/message-invalidations.ts", import.meta.url,
), "utf8");

test("deal conversations refresh through the existing authorized RPCs", () => {
  assert.match(conversation, /runWithOwnerAccess\(\s*client, expectedOwnerId, \(ownerClient\) => Promise\.all\(\[\s*listDealMessagePage\(ownerClient, dealId\),\s*includeStage \? loadDealStage\(ownerClient, dealId, expectedWorkspaceId\) : null,/);
  assert.match(conversation, /if \(currentRouteKey\.current !== requestedRouteKey\s*\|\| !ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)\) return null/);
  assert.match(conversation, /if \(refreshGeneration\.current !== requestedGeneration\) return null/);
  assert.doesNotMatch(conversation, /\.from\(["']deal_private_messages["']\)/);
  assert.doesNotMatch(conversation, /\.from\(["']in_app_notifications["']\)/);
});

test("private message invalidations use an owner-only topic with no message payload", () => {
  assert.ok(notifications.includes("client.channel(`user:${userId.toLowerCase()}:notifications`, {"));
  assert.ok(notifications.includes("config: { private: true }"));
  assert.ok(notifications.includes('channel.on("broadcast", { event: "notifications_changed" }, onChange)'));
  assert.ok(broadcastMigration.includes("topic = 'user:' || (select auth.uid())::text || ':notifications'"));
  assert.ok(broadcastMigration.includes("perform realtime.send(\n    '{}'::jsonb,\n    'notifications_changed'"));
  assert.match(messageNotifications, /v_event := 'private_message'/);
  assert.ok(messageNotifications.includes("after insert on cosign_private.deal_message_notification_outbox"));
  assert.ok(messageNotifications.includes("record_message_notification_from_outbox"));
  assert.ok(invalidations.includes('"deal_messages_changed"'));
  assert.ok(invalidations.includes('"campaign_room_messages_changed"'));
  assert.ok(invalidations.includes("config: { private: true }"));
  assert.ok(invalidations.includes("() => onChange()"));
  assert.doesNotMatch(invalidations, /payload\.(?:body|message|content)/i);
});

test("deal realtime, reconnect, focus, page return, and network return share a guarded refresh", () => {
  assert.match(conversation, /subscribeToDealMessageChanges\(\s*client, dealId, scheduleRefresh, scheduleRefresh, scheduleRefresh/);
  assert.match(conversation, /const refresh = useCallback\(async \(includeStage = false\)/);
  assert.match(conversation, /listDealMessagePage\(ownerClient, dealId\)/);
  assert.match(conversation, /if \(refreshInFlight\) \{\s*refreshQueued = true;\s*return;/);
  assert.match(conversation, /window\.addEventListener\("focus", scheduleRefresh\)/);
  assert.match(conversation, /window\.addEventListener\("pageshow", scheduleRefresh\)/);
  assert.match(conversation, /window\.addEventListener\("online", scheduleRefresh\)/);
  assert.match(conversation, /document\.addEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(conversation, /currentRouteKey\.current !== subscribedRouteKey/);
  assert.match(conversation, /setLoadState\(\(current\) => current === "loading" \? "error" : current\)/);
  assert.match(conversation, /const isCurrent = \(\) => active && currentRouteKey\.current === requestedRouteKey\s*&& ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)/);
  assert.match(conversation, /const initialRefresh = refresh\(true\);\s*const initialRefreshGeneration = refreshGeneration\.current;\s*void initialRefresh\.catch\(\(\) => \{\s*if \(isCurrent\(\)\s*&& refreshGeneration\.current === initialRefreshGeneration\) setLoadState\("error"\);/);
  assert.match(conversation, /document\.visibilityState !== "visible"/);
  assert.match(conversation, /unsubscribe\(\);[\s\S]*?window\.removeEventListener\("focus", scheduleRefresh\)[\s\S]*?window\.removeEventListener\("online", scheduleRefresh\)[\s\S]*?document\.removeEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(conversation, /liveRefreshRetryRef\.current\?\.\(\)/);
});

test("conversation refreshes reconcile stage so read-only composer state stays current", () => {
  assert.match(conversation, /const refreshWhenCurrent = async \(\) => \{[\s\S]*?const refreshedMessages = await refresh\(true\)/);
  assert.match(conversation, /async function reloadHistory\(\) \{[\s\S]*?await refresh\(true\)/);
  assert.match(conversation, /async function refreshConfirmedMessage\([^\n]+\) \{\s*try \{\s*await refresh\(true\)/);
  assert.match(conversation, /markMessageSent\(messageId, messageBody\);\s*await refreshConfirmedMessage\(ownerRead, requestedRouteKey\)/);
  assert.match(conversation, /const readOnly = stage === "completed" \|\| stage === "read_only_archive"/);
});

test("campaign room subscribes only to its selected messages channel", () => {
  assert.match(campaignRoom, /subscribeToCampaignRoomMessageChanges\(\s*client, context\.campaignId, channel,/);
  assert.match(campaignRoom, /if \(tab === "brief" \|\| currentTab\.current !== tab\) return/);
  assert.match(campaignRoom, /void refresh\(channel\)/);
  assert.match(campaignRoom, /if \(refreshInFlight\) \{\s*refreshQueued = true;\s*return;/);
  assert.match(campaignRoom, /unsubscribe\(\);[\s\S]*?window\.removeEventListener\("focus", refreshVisibleChannel\)/);
});

test("desktop Enter sends while Shift+Enter and touch keyboards keep multiline entry", () => {
  assert.match(conversation, /event\.key !== "Enter" \|\| event\.shiftKey \|\| event\.repeat/);
  assert.match(conversation, /event\.nativeEvent\.isComposing/);
  assert.match(conversation, /window\.matchMedia\("\(pointer: coarse\)"\)\.matches/);
  assert.match(conversation, /event\.preventDefault\(\);\s*void send\(pending\);/);
  assert.match(conversation, /Enter to send · Shift\+Enter for a new line/);
});
