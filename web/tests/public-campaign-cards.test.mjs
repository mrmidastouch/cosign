import assert from "node:assert/strict";
import test from "node:test";
import { listPublicCampaignCards } from "../src/lib/supabase/public-campaign-cards.ts";

const first = {
  campaign_id: "11111111-1111-1111-1111-111111111111",
  published_at: "2026-09-25T12:00:00+00:00",
  published_version: 2,
  campaign_type: "tiktok_shop",
  brand_handle: "brand",
};

test("Board reader sends normalized filters and derives a fixed-page cursor", async () => {
  let request;
  const client = { rpc: async (name, args) => {
    request = { name, args };
    return { data: [first], error: null };
  } };
  const page = await listPublicCampaignCards(client, {
    kind: "tiktok_shop", search: "  product  ", limit: 1,
  });
  assert.deepEqual(request, {
    name: "list_public_campaign_cards",
    args: {
      p_kind: "tiktok_shop", p_search: "product",
      p_before_at: null, p_before_id: null, p_limit: 1,
    },
  });
  assert.deepEqual(page, { cards: [first], nextCursor: {
    publishedAt: first.published_at, campaignId: first.campaign_id,
  } });

  await listPublicCampaignCards(client, {
    before: page.nextCursor, limit: 20,
  });
  assert.equal(request.args.p_before_at, first.published_at);
  assert.equal(request.args.p_before_id, first.campaign_id);
});

test("short and empty Board pages end pagination", async () => {
  const one = { rpc: async () => ({ data: [first], error: null }) };
  assert.equal((await listPublicCampaignCards(one, { limit: 2 })).nextCursor, null);
  const empty = { rpc: async () => ({ data: [], error: null }) };
  assert.deepEqual(await listPublicCampaignCards(empty), { cards: [], nextCursor: null });
});

test("invalid page arguments stop before RPC; server failures are preserved", async () => {
  let calls = 0;
  const client = { rpc: async () => { calls++; return { data: null, error: null }; } };
  await assert.rejects(listPublicCampaignCards(client, { limit: 51 }), /page size/);
  await assert.rejects(listPublicCampaignCards(client, {
    before: { publishedAt: "", campaignId: first.campaign_id },
  }), /cursor is incomplete/);
  assert.equal(calls, 0);
  await assert.rejects(listPublicCampaignCards(client), /not confirmed/);
  const failed = { rpc: async () => ({ data: null, error: new Error("network") }) };
  await assert.rejects(listPublicCampaignCards(failed), /network/);
});
