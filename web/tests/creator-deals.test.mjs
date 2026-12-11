import assert from "node:assert/strict";
import test from "node:test";
import {
  listCreatorDealPage, respondToCreatorOutreachOffer, signDealBrandAvatar,
} from "../src/lib/supabase/creator-deals.ts";

const dealId = "11111111-1111-4111-8111-111111111111";
const nextId = "22222222-2222-4222-8222-222222222222";
const campaignId = "33333333-3333-4333-8333-333333333333";
const brandId = "44444444-4444-4444-8444-444444444444";
const acceptedAt = "2026-09-25T12:00:00Z";
const card = {
  deal_id: dealId, campaign_id: campaignId, campaign_version: 2,
  accepted_at: acceptedAt, deal_stage: "contract_pending",
  deal_origin: "campaign_application",
  campaign_type: "ugc", title: "Real campaign",
  brand_profile_id: brandId, brand_handle: "real_brand",
  brand_display_name: "Real Brand", brand_avatar_path: null,
};

test("Creator Deals reader uses a one-row lookahead and pinned cursor", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [card, { ...card, deal_id: nextId }], error: null };
  } };
  const page = await listCreatorDealPage(client, { limit: 1 });
  assert.deepEqual(page.deals, [card]);
  assert.deepEqual(page.nextCursor, { acceptedAt, dealId });
  assert.deepEqual(calls, [{ name: "list_creator_deal_cards", args: {
    p_before_at: null, p_before_id: null, p_limit: 2,
  } }]);
  await listCreatorDealPage(client, { limit: 1, before: page.nextCursor });
  assert.deepEqual(calls[1].args, {
    p_before_at: acceptedAt, p_before_id: dealId, p_limit: 2,
  });
});

test("Creator Deals reader rejects invalid limits, cursors, and response states", async () => {
  let calls = 0;
  const client = { rpc: async () => {
    calls++;
    return { data: [{ ...card, deal_stage: "signed_without_contract" }], error: null };
  } };
  await assert.rejects(listCreatorDealPage(client, { limit: 50 }), /Invalid/);
  await assert.rejects(listCreatorDealPage(client, {
    before: { acceptedAt: "bad date", dealId },
  }), /Invalid/);
  assert.equal(calls, 0);
  await assert.rejects(listCreatorDealPage(client), /not confirmed/);
  assert.equal(calls, 1);
});

test("Creator Deals reader preserves verified Brand outreach provenance", async () => {
  const client = { rpc: async () => ({
    data: [{ ...card, deal_stage: "accepted_or_outreach", deal_origin: "brand_outreach" }],
    error: null,
  }) };
  const page = await listCreatorDealPage(client);
  assert.equal(page.deals[0].deal_origin, "brand_outreach");
  await assert.rejects(listCreatorDealPage({ rpc: async () => ({
    data: [{ ...card, deal_origin: "unknown" }], error: null,
  }) }), /not confirmed/);
});

test("Creator outreach response sends the exact state and request key", async () => {
  const calls = [];
  const attempt = {
    dealId: dealId.toUpperCase(), expectedState: "sent", action: "accept",
    requestId: "55555555-5555-4555-8555-555555555555".toUpperCase(),
  };
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [{ deal_id: dealId, creator_response: "accepted" }], error: null };
  } };
  assert.deepEqual(await respondToCreatorOutreachOffer(client, attempt), {
    dealId, creatorResponse: "accepted",
  });
  assert.deepEqual(calls, [{ name: "respond_to_campaign_outreach_offer", args: {
    p_deal_id: dealId, p_expected_state: "sent", p_action: "accept",
    p_request_id: "55555555-5555-4555-8555-555555555555",
  } }]);
});

test("Creator outreach response accepts only confirmed outcomes and valid attempts", async () => {
  let calls = 0;
  const client = { rpc: async () => {
    calls++;
    return { data: [{ deal_id: dealId, creator_response: "expired" }], error: null };
  } };
  await assert.rejects(respondToCreatorOutreachOffer(client, {
    dealId, expectedState: "created", action: "accept", requestId: nextId,
  }), /Invalid/);
  await assert.rejects(respondToCreatorOutreachOffer(client, {
    dealId, expectedState: "sent", action: "ignore", requestId: nextId,
  }), /Invalid/);
  assert.equal(calls, 0);
  assert.deepEqual(await respondToCreatorOutreachOffer(client, {
    dealId, expectedState: "sent", action: "accept", requestId: nextId,
  }), { dealId, creatorResponse: "expired" });
  assert.equal(calls, 1);
  await assert.rejects(respondToCreatorOutreachOffer({ rpc: async () => ({
    data: [{ deal_id: nextId, creator_response: "accepted" }], error: null,
  }) }, {
    dealId, expectedState: "sent", action: "accept", requestId: nextId,
  }), /not confirmed/);
});

test("Brand avatar signing requires a path under that Brand profile", async () => {
  const calls = [];
  const client = { storage: { from: (bucket) => {
    assert.equal(bucket, "brand-public-media");
    return { createSignedUrl: async (path, seconds) => {
      calls.push([path, seconds]);
      return { data: { signedUrl: "https://example.test/brand-avatar" }, error: null };
    } };
  } } };
  assert.equal(await signDealBrandAvatar(client, {
    ...card, brand_avatar_path: `brand-public-media/${campaignId}/a.png`,
  }), null);
  assert.equal(calls.length, 0);
  const filename = "55555555-5555-4555-8555-555555555555.jpg";
  assert.equal(await signDealBrandAvatar(client, {
    ...card, brand_avatar_path: `brand-public-media/${brandId}/${filename}`,
  }), "https://example.test/brand-avatar");
  assert.deepEqual(calls, [[`${brandId}/${filename}`, 300]]);
});
