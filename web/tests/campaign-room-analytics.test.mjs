import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const [room, deal, circles, analytics, migration] = await Promise.all([
  readFile(new URL("../src/components/campaign-room.tsx", import.meta.url), "utf8"),
  readFile(new URL("../src/components/deals/deal-conversation.tsx", import.meta.url), "utf8"),
  readFile(new URL("../src/components/community/creator-circles.tsx", import.meta.url), "utf8"),
  readFile(new URL("../src/lib/supabase/product-analytics.ts", import.meta.url), "utf8"),
  readFile(new URL(
    "../../supabase/migrations/20261104000300_product_analytics_campaign_room_messages.sql",
    import.meta.url,
  ), "utf8"),
]);

test("campaign-room sends use a separate consent-gated aggregate event", () => {
  assert.ok(room.includes('productAnalytics?.track("campaign_room_message_sent", attempt?.messageId)'));
  assert.ok(!room.includes('productAnalytics?.track("deal_message_sent")'));
  assert.ok(deal.includes('analyticsRef.current?.track("deal_message_sent", messageId)'));
  assert.ok(deal.includes("markMessageSent(messageId, messageBody)"));
  assert.ok(deal.includes("markMessageSent(confirmedMessageId, pendingAttempt.body)"));
  assert.ok(deal.includes("markMessageSent(confirmed, attempt.body)"));
  assert.ok(circles.includes('productAnalytics?.track("creator_circle_message_sent")'));
  assert.ok(analytics.includes('| "campaign_room_message_sent"'));
  assert.ok(migration.includes("'campaign_room_message_sent'"));
  assert.ok(migration.includes("'creator_campaign_room', 'brand_campaign_room'"));
  assert.ok(!/p_(?:body|message_id|campaign_id)|message body/i.test(migration));
});
