import assert from "node:assert/strict";
import test from "node:test";
import {
  getBrandApplicantDetail, listBrandApplicantPage, signApplicantAvatar,
} from "../src/lib/supabase/brand-applicants.ts";

const campaignId = "11111111-1111-4111-8111-111111111111";
const creatorId = "22222222-2222-4222-8222-222222222222";
const firstId = "33333333-3333-4333-8333-333333333333";
const secondId = "44444444-4444-4444-8444-444444444444";
const row = (id, at) => ({
  application_id: id, campaign_id: campaignId, campaign_version: 2,
  application_state: "submitted", pitch: null, submitted_at: at,
  creator_profile_id: creatorId, creator_handle: "creator_one",
  creator_display_name: "Creator One", creator_avatar_path: null,
  creator_bio: null, creator_experience: "Experienced",
  creator_niches: ["beauty"], creator_signature: ["editing"],
  creator_work_example_urls: ["https://example.com/work"],
  selected_accounts: [{ position: 1, platform: "tiktok_shop",
    display_handle: "@creator", state: "healthy",
    ownership_verified_at: "2026-09-25T10:00:00Z", last_synced_at: null }],
});

test("applicant reader sends scoped filters and a one-row lookahead cursor", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [row(firstId, "2026-09-25T12:00:00Z"),
      row(secondId, "2026-09-25T11:00:00Z")], error: null };
  } };
  const page = await listBrandApplicantPage(client, campaignId, {
    version: 2, filter: "to_review", search: "Creator", limit: 1,
  });
  assert.deepEqual(page.applicants.map((item) => item.application_id), [firstId]);
  assert.deepEqual(page.nextCursor, {
    submittedAt: "2026-09-25T12:00:00Z", applicationId: firstId,
  });
  assert.deepEqual(calls, [{ name: "list_brand_applicants", args: {
    p_campaign_id: campaignId, p_campaign_version: 2, p_filter: "to_review",
    p_search: "Creator", p_before_at: null, p_before_id: null, p_limit: 2,
  } }]);
});

test("invalid search, cursor, version, and page limit never reach the RPC", async () => {
  let calls = 0;
  const client = { rpc: async () => { calls++; return { data: [], error: null }; } };
  await assert.rejects(listBrandApplicantPage(client, campaignId, { search: " creator" }),
    /Invalid Brand applicant/);
  await assert.rejects(listBrandApplicantPage(client, campaignId, { version: 0 }),
    /Invalid Brand applicant/);
  await assert.rejects(listBrandApplicantPage(client, campaignId, { limit: 50 }),
    /Invalid Brand applicant/);
  await assert.rejects(listBrandApplicantPage(client, campaignId, { before: {
    submittedAt: "not a date", applicationId: firstId,
  } }), /Invalid Brand applicant/);
  assert.equal(calls, 0);
});

test("unexpected campaign or unscoped account evidence fails closed", async () => {
  const client = { rpc: async () => ({
    data: [{ ...row(firstId, "2026-09-25T12:00:00Z"),
      campaign_id: "55555555-5555-4555-8555-555555555555" }], error: null,
  }) };
  await assert.rejects(listBrandApplicantPage(client, campaignId), /not confirmed/);
  client.rpc = async () => ({
    data: [{ ...row(firstId, "2026-09-25T12:00:00Z"),
      selected_accounts: [{ position: 1, platform: "unknown" }] }], error: null,
  });
  await assert.rejects(listBrandApplicantPage(client, campaignId), /not confirmed/);
  client.rpc = async () => ({
    data: [row(firstId, "2026-09-25T12:00:00Z")], error: null,
  });
  await assert.rejects(listBrandApplicantPage(client, campaignId, { version: 3 }),
    /not confirmed/);
});

test("avatar signing accepts only the published Creator's own profile path", async () => {
  const calls = [];
  const client = { storage: { from: (bucket) => {
    calls.push(bucket);
    return { createSignedUrl: async (name, ttl) => {
      calls.push([name, ttl]);
      return { data: { signedUrl: "https://signed.example/avatar" }, error: null };
    } };
  } } };
  const applicant = row(firstId, "2026-09-25T12:00:00Z");
  assert.equal(await signApplicantAvatar(client, { ...applicant,
    creator_avatar_path: `public-profile-media/${creatorId}/${firstId}.jpg`,
  }), "https://signed.example/avatar");
  assert.deepEqual(calls, ["public-profile-media", [`${creatorId}/${firstId}.jpg`, 300]]);
  assert.equal(await signApplicantAvatar(client, { ...applicant,
    creator_avatar_path: `public-profile-media/${campaignId}/${firstId}.jpg`,
  }), null);
  assert.equal(await signApplicantAvatar(client, { ...applicant, creator_handle: null,
    creator_avatar_path: `public-profile-media/${creatorId}/${firstId}.jpg`,
  }), null);
  assert.equal(calls.length, 2);
});

test("exact applicant detail requests only the selected application", async () => {
  const calls = [];
  const detail = row(firstId, "2026-09-25T12:00:00Z");
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [detail], error: null };
  } };
  assert.deepEqual(await getBrandApplicantDetail(client, campaignId, firstId), detail);
  assert.deepEqual(calls, [{ name: "get_brand_applicant", args: {
    p_application_id: firstId, p_campaign_id: campaignId,
  } }]);
  await assert.rejects(getBrandApplicantDetail(client, campaignId, "bad"), /Invalid/);
  assert.equal(calls.length, 1);
  client.rpc = async () => ({ data: [row(secondId, detail.submitted_at)], error: null });
  await assert.rejects(getBrandApplicantDetail(client, campaignId, firstId), /not confirmed/);
  client.rpc = async () => ({ data: [], error: null });
  assert.equal(await getBrandApplicantDetail(client, campaignId, firstId), null);
});
