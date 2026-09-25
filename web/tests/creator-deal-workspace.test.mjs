import assert from "node:assert/strict";
import { test } from "node:test";
import {
  getCreatorDealWorkspace,
  getCreatorDealWorkspaceMedia,
} from "../src/lib/supabase/creator-deal-workspace.ts";

const dealId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const campaignId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const brandId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const avatarId = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const imageId = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee";

function workspace(overrides = {}) {
  return {
    deal_id: dealId,
    campaign_id: campaignId,
    campaign_version: 3,
    accepted_at: "2026-09-25T12:00:00.000Z",
    deal_stage: "accepted_or_outreach",
    deal_origin: "brand_outreach",
    campaign_type: "tiktok_shop",
    title: "Summer launch",
    brand_profile_id: brandId,
    brand_handle: "cosignbrand",
    brand_display_name: "Cosign Brand",
    brand_avatar_path: `brand-public-media/${brandId}/${avatarId}.png`,
    brief: "Create a product video",
    requirements: null,
    deliverables_summary: "One linked video",
    deliverable_items: [{ id: "ffffeeee-dddd-4ccc-8bbb-aaaaaaaaaaaa",
      title: "Product video", instructions: "Link to the final post." }],
    rights_summary: null,
    account_requirements: null,
    due_at: null,
    examples: [{ position: 1, reference_url: "https://example.test/video", note: "Example" }],
    shop_images: [{ position: 1, storage_path: `campaign-shop-media/${campaignId}/${imageId}.jpg` }],
    ...overrides,
  };
}

function rpcClient(data, error = null) {
  const calls = [];
  return {
    calls,
    rpc: async (...args) => { calls.push(args); return { data, error }; },
  };
}

test("loads one exact, version-pinned deal workspace", async () => {
  const client = rpcClient([workspace()]);
  const result = await getCreatorDealWorkspace(client, dealId.toUpperCase());
  assert.equal(result.campaign_version, 3);
  assert.equal(result.deal_origin, "brand_outreach");
  assert.equal(result.deliverable_items[0].title, "Product video");
  assert.equal(client.calls[0][0], "get_creator_deal_workspace");
  assert.equal(client.calls[0][1].p_deal_id, dealId);
});

test("does not query for malformed identifiers and treats no row as unavailable", async () => {
  const malformed = rpcClient([]);
  assert.equal(await getCreatorDealWorkspace(malformed, "bad-id"), null);
  assert.equal(malformed.calls.length, 0);
  assert.equal(await getCreatorDealWorkspace(rpcClient([]), dealId), null);
});

test("rejects mismatched and malformed server rows", async () => {
  await assert.rejects(getCreatorDealWorkspace(rpcClient([workspace({ deal_id: campaignId })]), dealId),
    /not confirmed/);
  await assert.rejects(getCreatorDealWorkspace(rpcClient([workspace({ campaign_version: 0 })]), dealId),
    /not confirmed/);
  await assert.rejects(getCreatorDealWorkspace(rpcClient([workspace({
    deliverable_items: [{ id: "bad", title: "Broken" }],
  })]), dealId), /not confirmed/);
  await assert.rejects(getCreatorDealWorkspace(rpcClient(null), dealId), /not confirmed/);
  await assert.rejects(getCreatorDealWorkspace(rpcClient(null, new Error("offline")), dealId), /offline/);
});

test("signs only media paths owned by the returned Brand and campaign", async () => {
  const calls = [];
  const client = {
    storage: {
      from(bucket) {
        return { createSignedUrl: async (name, ttl) => {
          calls.push({ bucket, name, ttl });
          return { data: { signedUrl: `https://storage.test/${bucket}/${name}` }, error: null };
        } };
      },
    },
  };
  const result = await getCreatorDealWorkspaceMedia(client, workspace({ shop_images: [
    { position: 1, storage_path: `campaign-shop-media/${campaignId}/${imageId}.jpg` },
    { position: 2, storage_path: `campaign-shop-media/${brandId}/${imageId}.jpg` },
  ] }));
  assert.equal(result.brandAvatarUrl, `https://storage.test/brand-public-media/${brandId}/${avatarId}.png`);
  assert.equal(result.shopImageUrls.length, 1);
  assert.equal(calls.length, 2);
  assert.ok(calls.every((call) => call.ttl === 300));
});
