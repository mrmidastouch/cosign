import test from "node:test";
import assert from "node:assert/strict";
import {
  loadMyCreatorCampaignDeadlinePage,
  parseCreatorCampaignDeadlinePage,
} from "../src/lib/creator-campaign-calendar.ts";

const firstDeadline = {
  deal_id: "11111111-1111-4111-8111-111111111111",
  campaign_id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
  campaign_version: 3,
  due_at: "2026-11-07T10:00:00.000001Z",
  deal_stage: "in_progress",
  title: "First deadline",
  brand_profile_id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
  brand_handle: "cosign-studio",
  brand_display_name: "Cosign Studio",
  post_tracking_eligible: false,
  linked_post_count: 0,
  post_tracking_platform: null,
};

const secondDeadline = {
  ...firstDeadline,
  deal_id: "22222222-2222-4222-8222-222222222222",
  due_at: "2026-11-07T10:00:00.000002Z",
  title: "Second deadline",
};

test("calendar pagination preserves microseconds at its cursor boundary", async () => {
  const firstPage = parseCreatorCampaignDeadlinePage([firstDeadline, secondDeadline], null, 1);
  assert.ok(firstPage);
  assert.equal(firstPage.deadlines[0].deal_id, firstDeadline.deal_id);
  assert.deepEqual(firstPage.nextCursor, {
    due_at: firstDeadline.due_at,
    deal_id: firstDeadline.deal_id,
  });

  const calls = [];
  const secondPage = await loadMyCreatorCampaignDeadlinePage({
    async rpc(name, args) {
      calls.push({ name, args });
      return { data: [secondDeadline], error: null };
    },
  }, firstPage.nextCursor);

  assert.deepEqual(calls, [{
    name: "list_my_creator_campaign_deadlines",
    args: {
      p_before_due_at: firstDeadline.due_at,
      p_before_deal_id: firstDeadline.deal_id,
      p_limit: 31,
    },
  }]);
  assert.equal(secondPage.deadlines[0].deal_id, secondDeadline.deal_id);
  assert.equal(secondPage.nextCursor, null);
});

test("calendar rejects malformed, duplicate, and out-of-order deadline rows", () => {
  assert.equal(parseCreatorCampaignDeadlinePage([firstDeadline, firstDeadline]), null);
  assert.equal(parseCreatorCampaignDeadlinePage([
    secondDeadline,
    firstDeadline,
  ]), null);
  assert.equal(parseCreatorCampaignDeadlinePage([
    { ...firstDeadline, due_at: "not-a-timestamp" },
  ]), null);
});

test("calendar preserves YouTube and other entries on the same page", () => {
  const youtube = { ...firstDeadline, post_tracking_eligible: true, post_tracking_platform: "youtube", linked_post_count: 2 };
  const page = parseCreatorCampaignDeadlinePage([youtube, secondDeadline]);
  assert.deepEqual(page?.deadlines, [youtube, secondDeadline]);
  assert.equal(parseCreatorCampaignDeadlinePage([{ ...youtube, post_tracking_platform: "unknown" }]), null);
  assert.equal(parseCreatorCampaignDeadlinePage([{ ...youtube, post_tracking_eligible: false }]), null);
});
