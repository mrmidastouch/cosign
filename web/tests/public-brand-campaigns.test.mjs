import assert from "node:assert/strict";
import test from "node:test";
import { listPublicBrandCampaignCards } from "../src/lib/supabase/public-brand-campaigns.ts";

const card = (id, publishedAt = "2026-09-25T12:00:00Z") => ({
  campaign_id: id,
  published_at: publishedAt,
  published_version: 2,
  campaign_type: "ugc",
  application_intake: "open",
  brand_profile_id: "11111111-1111-1111-1111-111111111111",
  brand_handle: "brand",
});

test("Brand campaign reader is handle-scoped and fetches one extra row for pagination", async () => {
  const rows = [
    card("00000000-0000-0000-0000-000000000001"),
    card("00000000-0000-0000-0000-000000000002", "2026-09-24T12:00:00Z"),
    card("00000000-0000-0000-0000-000000000003", "2026-09-23T12:00:00Z"),
  ];
  let request;
  const client = { rpc: async (name, args) => {
    request = { name, args };
    return { data: rows, error: null };
  } };

  const page = await listPublicBrandCampaignCards(client, "brand", {
    before: { publishedAt: "2026-09-26T12:00:00Z", campaignId: "ffffffff-ffff-ffff-ffff-ffffffffffff" },
    limit: 2,
  });
  assert.deepEqual(request, {
    name: "list_public_brand_campaign_cards",
    args: {
      p_brand_handle: "brand",
      p_before_at: "2026-09-26T12:00:00Z",
      p_before_id: "ffffffff-ffff-ffff-ffff-ffffffffffff",
      p_limit: 3,
    },
  });
  assert.deepEqual(page, {
    cards: rows.slice(0, 2),
    nextCursor: { publishedAt: rows[1].published_at, campaignId: rows[1].campaign_id },
  });
});

test("short and empty Brand campaign pages end pagination", async () => {
  const one = { rpc: async () => ({ data: [card("00000000-0000-0000-0000-000000000001")], error: null }) };
  assert.equal((await listPublicBrandCampaignCards(one, "brand", { limit: 2 })).nextCursor, null);
  const empty = { rpc: async () => ({ data: [], error: null }) };
  assert.deepEqual(await listPublicBrandCampaignCards(empty, "brand"), { cards: [], nextCursor: null });
});

test("invalid Brand and cursor arguments stop before RPC", async () => {
  let calls = 0;
  const client = { rpc: async () => { calls++; return { data: [], error: null }; } };
  await assert.rejects(listPublicBrandCampaignCards(client, "  brand"), /valid Brand handle/);
  await assert.rejects(listPublicBrandCampaignCards(client, "brand", { limit: 21 }), /page size/);
  await assert.rejects(listPublicBrandCampaignCards(client, "brand", {
    before: { publishedAt: "", campaignId: "00000000-0000-0000-0000-000000000001" },
  }), /cursor is incomplete/);
  await assert.rejects(listPublicBrandCampaignCards(client, "brand", {
    before: { publishedAt: "not a date", campaignId: "bad-id" },
  }), /cursor is invalid/);
  assert.equal(calls, 0);
});

test("Brand RPC errors propagate and unconfirmed data is rejected", async () => {
  const failed = { rpc: async () => ({ data: null, error: new Error("network unavailable") }) };
  await assert.rejects(listPublicBrandCampaignCards(failed, "brand"), /network unavailable/);
  const missing = { rpc: async () => ({ data: null, error: null }) };
  await assert.rejects(listPublicBrandCampaignCards(missing, "brand"), /not confirmed/);
});
