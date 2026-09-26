import assert from "node:assert/strict";
import test from "node:test";
import { getPublicCampaignCardMedia, listPublicCampaignCards } from "../src/lib/supabase/public-campaign-cards.ts";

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

test("Board media signs only paths under the returned Brand and campaign", async () => {
  const calls = [];
  const client = { storage: { from: (bucket) => ({ createSignedUrl: async (name) => {
    calls.push({ bucket, name });
    return { data: { signedUrl: `${bucket}/${name}` }, error: null };
  } }) } };
  const card = {
    ...first,
    brand_profile_id: "22222222-2222-2222-2222-222222222222",
    brand_avatar_path: "brand-public-media/22222222-2222-2222-2222-222222222222/33333333-3333-3333-3333-333333333333.png",
    shop_image_path: "campaign-shop-media/11111111-1111-1111-1111-111111111111/44444444-4444-4444-4444-444444444444.jpg",
  };
  const media = await getPublicCampaignCardMedia(client, card);
  assert.equal(calls.length, 2);
  assert.equal(media.brandAvatarUrl, calls[0].bucket + "/" + calls[0].name);
  assert.equal(media.shopImageUrl, calls[1].bucket + "/" + calls[1].name);

  calls.length = 0;
  const invalid = await getPublicCampaignCardMedia(client, {
    ...card,
    campaign_type: "ugc",
    brand_avatar_path: "brand-public-media/00000000-0000-0000-0000-000000000000/photo.png",
  });
  assert.deepEqual(invalid, { brandAvatarUrl: null, shopImageUrl: null });
  assert.equal(calls.length, 0);
});

test("Brand profile campaign cards reuse the already signed profile avatar", async () => {
  const calls = [];
  const client = { storage: { from: (bucket) => ({ createSignedUrl: async (name) => {
    calls.push({ bucket, name });
    return { data: { signedUrl: `${bucket}/${name}` }, error: null };
  } }) } };
  const card = {
    ...first,
    brand_profile_id: "22222222-2222-2222-2222-222222222222",
    brand_avatar_path: "brand-public-media/22222222-2222-2222-2222-222222222222/33333333-3333-3333-3333-333333333333.png",
    shop_image_path: "campaign-shop-media/11111111-1111-1111-1111-111111111111/44444444-4444-4444-4444-444444444444.jpg",
  };
  const media = await getPublicCampaignCardMedia(client, card, {
    brandAvatarUrl: "already-signed-brand-avatar",
  });
  assert.equal(media.brandAvatarUrl, "already-signed-brand-avatar");
  assert.equal(media.shopImageUrl, calls[0].bucket + "/" + calls[0].name);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].bucket, "campaign-shop-media");
});
