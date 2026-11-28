import assert from "node:assert/strict";
import { test } from "node:test";
import { oldestBrandCampaign, refreshBrandCampaignPages } from "../src/lib/brand-campaign-page-refresh.ts";

const row = (id, micros) => ({ campaign_id: id, updated_at: `2026-11-27T12:00:00.${micros}Z` });
const cursor = (item) => ({ campaignId: item.campaign_id, updatedAt: item.updated_at });

test("refresh follows new cursors through the oldest loaded campaign after arrivals", async () => {
  const old = [row("b", "000004"), row("c", "000003"), row("d", "000002"), row("e", "000001")];
  const fresh = [row("a", "000005"), ...old, row("f", "000000")];
  const reads = [];
  const page = await refreshBrandCampaignPages(oldestBrandCampaign(old), async (before) => {
    reads.push(before);
    const start = before ? fresh.findIndex((item) => item.campaign_id === before.campaignId) + 1 : 0;
    const items = fresh.slice(start, start + 2);
    return { items, nextCursor: items.length === 2 ? cursor(items.at(-1)) : null };
  }, () => true);
  assert.deepEqual(page.items.map((item) => item.campaign_id), ["a", "b", "c", "d", "e", "f"]);
  assert.equal(reads.length, 3, "a new arrival must not push the oldest loaded campaign out of view");
  assert.equal(page.nextCursor.campaignId, "f");
});

test("a later-page failure or superseding refresh never returns a partial replacement", async () => {
  const old = [row("d", "000002"), row("e", "000001")];
  let reads = 0;
  await assert.rejects(refreshBrandCampaignPages(oldestBrandCampaign(old), async () => {
    if (++reads === 2) throw new Error("offline");
    const items = [row("a", "000005"), row("b", "000004")];
    return { items, nextCursor: cursor(items.at(-1)) };
  }, () => true), /offline/);
  let current = true;
  const canceled = await refreshBrandCampaignPages(oldestBrandCampaign(old), async () => {
    current = false;
    return { items: [row("a", "000005")], nextCursor: null };
  }, () => current);
  assert.equal(canceled, null);
});
