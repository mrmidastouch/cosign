import assert from "node:assert/strict";
import test from "node:test";
import { listBrandCampaignSummaries } from "../src/lib/supabase/brand-campaign-summaries.ts";
import { brandDeskPendingReviews } from "../src/lib/desks/desk-model.ts";

const workspace = "11111111-1111-1111-1111-111111111111";
const campaign = "22222222-2222-2222-2222-222222222222";
const summary = {
  campaign_id: campaign, latest_version: 3,
  updated_at: "2026-09-25T14:00:00Z",
  applicant_count: 2, pending_review_count: 1,
};

test("Brand list sends the owner workspace and derives a complete cursor", async () => {
  let request;
  const client = { rpc: async (name, args) => {
    request = { name, args };
    return { data: [summary], error: null };
  } };
  const page = await listBrandCampaignSummaries(client, workspace, null, 1);
  assert.deepEqual(request, {
    name: "list_brand_campaign_summaries",
    args: { p_workspace_id: workspace, p_before_at: null, p_before_id: null, p_limit: 1 },
  });
  assert.deepEqual(page.nextCursor, {
    updatedAt: summary.updated_at, campaignId: campaign,
  });
  await listBrandCampaignSummaries(client, workspace, page.nextCursor);
  assert.equal(request.args.p_before_at, summary.updated_at);
  assert.equal(request.args.p_before_id, campaign);
});

test("Brand list rejects invalid pages and unconfirmed server results", async () => {
  let calls = 0;
  const client = { rpc: async () => { calls++; return { data: [], error: null }; } };
  await assert.rejects(listBrandCampaignSummaries(client, "not-a-workspace"), /Invalid/);
  await assert.rejects(listBrandCampaignSummaries(client, workspace, null, 51), /Invalid/);
  await assert.rejects(listBrandCampaignSummaries(client, workspace, {
    updatedAt: "", campaignId: campaign,
  }), /Invalid/);
  assert.equal(calls, 0);
  const invalid = { rpc: async () => ({ data: [{ ...summary, pending_review_count: 3 }], error: null }) };
  await assert.rejects(listBrandCampaignSummaries(invalid, workspace), /not confirmed/);
  const denied = { rpc: async () => ({ data: null, error: new Error("brand_workspace_unavailable") }) };
  await assert.rejects(listBrandCampaignSummaries(denied, workspace), /brand_workspace_unavailable/);
});


test("Brand Desk counts pending applications across brief versions", async () => {
  const olderApplication = { ...summary, applicant_count: 0, pending_review_count: 0, all_pending_review_count: 2 };
  const client = { rpc: async () => ({ data: [olderApplication], error: null }) };
  const page = await listBrandCampaignSummaries(client, workspace);
  assert.equal(brandDeskPendingReviews(page.campaigns[0]), 2);
  assert.equal(brandDeskPendingReviews(summary), 1);
  const invalid = { rpc: async () => ({ data: [{...summary, all_pending_review_count: 0}], error: null }) };
  await assert.rejects(listBrandCampaignSummaries(invalid, workspace), /not confirmed/);
});
