import assert from "node:assert/strict";
import { test } from "node:test";
import {
  getCreatorDealWorkspace,
  getCreatorDealWorkspaceMedia,
} from "../src/lib/supabase/creator-deal-workspace.ts";
import { CreatorDealWorkspaceOwnerFence } from "../src/lib/creator-deal-workspace-owner.ts";
import { creatorDealBriefTerms } from "../src/lib/creator-deal-brief-terms.ts";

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
  assert.equal(await getCreatorDealWorkspace(rpcClient(null, {
    code: "42501", message: "creator_deal_unavailable",
  }), dealId), null);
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

test("Creator brief preserves the accepted fee and the separate Meta Ads budget", async () => {
  const posted = workspace({
    campaign_type: "meta_ads", shop_images: [], shop_details: null,
    flat_pay_minor: 17550, currency_code: "USD",
    meta_ads_details: {
      creative_scope: "Two vertical ads", usage_terms: "One month",
      planned_ad_budget_minor: 42500, ad_budget_currency_code: "USD",
    },
  });
  const result = await getCreatorDealWorkspace(rpcClient([posted]), dealId);
  const [compensation, ads] = creatorDealBriefTerms(result);
  assert.equal(compensation.label, "Compensation");
  assert.deepEqual(compensation.terms, [{ label: "Flat fee", value: "$175.50" }]);
  assert.equal(ads.label, "Meta Ads details");
  assert.deepEqual(ads.terms, [
    { label: "Creative scope", value: "Two vertical ads" },
    { label: "Usage terms", value: "One month" },
    { label: "Planned ad budget", value: "$425.00" },
  ]);
  await assert.rejects(getCreatorDealWorkspace(rpcClient([workspace({
    meta_ads_details: posted.meta_ads_details,
  })]), dealId), /not confirmed/);
  await assert.rejects(getCreatorDealWorkspace(rpcClient([{ ...posted, flat_pay_minor: "17550" }]),
    dealId), /not confirmed/);
});

test("Creator brief keeps Shop compensation and presents only usable product links", async () => {
  const result = await getCreatorDealWorkspace(rpcClient([workspace({
    commission_terms: "8% on attributable sales",
    product_terms: "One sample included",
    reimbursement_terms: "Up to $25 for materials",
    shop_details: {
      product_name: "Sample product",
      shop_product_url: "https://shop.example.test/product",
      product_video_url: "javascript:alert(1)",
    },
  })]), dealId);
  const [compensation, shop] = creatorDealBriefTerms(result);
  assert.deepEqual(compensation.terms.map(({ value }) => value),
    ["8% on attributable sales", "One sample included", "Up to $25 for materials"]);
  assert.deepEqual(shop.terms, [
    { label: "Product name", value: "Sample product" },
    { label: "Listing", value: "View on TikTok Shop", href: "https://shop.example.test/product" },
  ]);
  const legacy = await getCreatorDealWorkspace(rpcClient([workspace()]), dealId);
  assert.deepEqual(creatorDealBriefTerms(legacy), []);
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

test("mounted workspace reads are invalidated when the authenticated Creator changes", () => {
  const firstOwner = "11111111-1111-4111-8111-111111111111";
  const secondOwner = "22222222-2222-4222-8222-222222222222";
  const fence = new CreatorDealWorkspaceOwnerFence();

  assert.equal(fence.begin(firstOwner), null);
  assert.equal(fence.setOwner(firstOwner), true);
  const pendingFirstRead = fence.begin(firstOwner);
  assert.ok(pendingFirstRead);
  assert.equal(fence.isCurrent(pendingFirstRead, firstOwner), true);

  // Token refreshes for the same Creator keep the visible workspace current.
  assert.equal(fence.setOwner(firstOwner.toUpperCase()), false);
  assert.equal(fence.isCurrent(pendingFirstRead, firstOwner), true);

  // Switching accounts or signing out invalidates old private reads immediately.
  assert.equal(fence.setOwner(secondOwner), true);
  assert.equal(fence.isCurrent(pendingFirstRead, firstOwner), false);
  const secondRead = fence.begin(secondOwner);
  assert.ok(secondRead);
  assert.equal(fence.setOwner(null), true);
  assert.equal(fence.begin(secondOwner), null);
  assert.equal(fence.isCurrent(secondRead, secondOwner), false);
});
