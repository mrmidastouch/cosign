import assert from "node:assert/strict";
import test from "node:test";
import {
  getPublicCampaignDetail, getPublicCampaignDetailMedia,
} from "../src/lib/supabase/public-campaign-detail.ts";

const id = "11111111-1111-1111-1111-111111111111";
const brand = "22222222-2222-2222-2222-222222222222";
const detail = {
  campaign_id: id,
  published_version: 2,
  campaign_type: "tiktok_shop",
  deliverable_items: [],
  brand_profile_id: brand,
  brand_avatar_path: `brand-public-media/${brand}/33333333-3333-3333-3333-333333333333.png`,
  shop: { images: [
    { position: 1, storage_path: `campaign-shop-media/${id}/44444444-4444-4444-4444-444444444444.jpg` },
    { position: 2, storage_path: "campaign-shop-media/other/invalid.png" },
  ] },
};

test("public detail requests only the selected campaign and checks the response", async () => {
  let request;
  const client = { rpc: async (name, args) => {
    request = { name, args };
    return { data: detail, error: null };
  } };
  const loaded = await getPublicCampaignDetail(client, id.toUpperCase());
  assert.deepEqual(loaded, { ...detail, required_two_account_platforms: [] });
  assert.deepEqual(request, { name: "get_public_campaign_detail", args: { p_campaign_id: id } });
  assert.equal(await getPublicCampaignDetail(client, "not-a-uuid"), null);
  const missing = { rpc: async () => ({ data: null, error: null }) };
  assert.equal(await getPublicCampaignDetail(missing, id), null);
  const mismatched = { rpc: async () => ({ data: { ...detail, campaign_id: brand }, error: null }) };
  await assert.rejects(getPublicCampaignDetail(mismatched, id), /not confirmed/);
  const malformedChecklist = { rpc: async () => ({
    data: { ...detail, deliverable_items: [{ id: "bad", title: "Broken" }] }, error: null,
  }) };
  await assert.rejects(getPublicCampaignDetail(malformedChecklist, id), /not confirmed/);
  const malformedRequirement = { rpc: async () => ({
    data: { ...detail, required_two_account_platforms: ["instagram", "instagram"] }, error: null,
  }) };
  await assert.rejects(getPublicCampaignDetail(malformedRequirement, id), /not confirmed/);
  const pinnedPair = { rpc: async () => ({
    data: { ...detail, required_two_account_platforms: ["instagram"] }, error: null,
  }) };
  assert.deepEqual((await getPublicCampaignDetail(pinnedPair, id)).required_two_account_platforms,
    ["instagram"]);
});

test("public detail signs only matching Brand and registered Shop paths", async () => {
  const calls = [];
  const client = { storage: { from: (bucket) => ({ createSignedUrl: async (name) => {
    calls.push({ bucket, name });
    return { data: { signedUrl: `${bucket}/${name}` }, error: null };
  } }) } };
  const media = await getPublicCampaignDetailMedia(client, detail);
  assert.equal(calls.length, 2);
  assert.ok(media.brandAvatarUrl.startsWith("brand-public-media/"));
  assert.equal(media.shopImageUrls.length, 1);
  calls.length = 0;
  const ugc = await getPublicCampaignDetailMedia(client, {
    ...detail, campaign_type: "ugc", brand_avatar_path: null,
  });
  assert.deepEqual(ugc, { brandAvatarUrl: null, shopImageUrls: [] });
  assert.equal(calls.length, 0);
});

test("a stalled detail read fails while stalled media does not hide other images", async () => {
  const stalled = { rpc: () => new Promise(() => {}) };
  await assert.rejects(getPublicCampaignDetail(stalled, id, undefined, 10), /board_read_timeout/);
  const client = { storage: { from: (bucket) => ({ createSignedUrl: async () =>
    bucket === 'brand-public-media' ? await new Promise(() => {}) : { data: { signedUrl: 'https://example.test/product.jpg' }, error: null },
  }) } };
  const media = await getPublicCampaignDetailMedia(client, detail, 10);
  assert.deepEqual(media, { brandAvatarUrl: null, shopImageUrls: ['https://example.test/product.jpg'] });
});
