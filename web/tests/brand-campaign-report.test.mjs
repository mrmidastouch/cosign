import assert from "node:assert/strict";
import test from "node:test";
import { brandCampaignReportDenied, loadBrandCampaignReport } from "../src/lib/supabase/brand-campaign-report.ts";

const workspace = "ba340000-0000-4000-8000-000000000001";
const campaign = "ba340000-0000-4000-8000-000000000002";
const report = {
  campaign_id: campaign, campaign_type: "ugc", title: "Fixture campaign", as_of: "2026-11-25T20:00:00Z",
  applicants_available: true,
  applications: { total: 0, submitted: 0, under_review: 0, accepted: 0, passed: 0, withdrawn: 0, closed: 0 },
  deliverables: null, verified_post_links: null,
};
const mock = (row) => ({ rpc: async () => ({ data: [row], error: null }) });

test("campaign report makes one exact scoped request and preserves redacted and empty sections", async () => {
  const client = { rpc: async (name, args) => {
    assert.equal(name, "get_brand_campaign_activity_report");
    assert.deepEqual(args, { p_workspace_id: workspace, p_campaign_id: campaign });
    return { data: [report], error: null };
  } };
  assert.deepEqual(await loadBrandCampaignReport(client, workspace.toUpperCase(), campaign), report);
  await assert.rejects(loadBrandCampaignReport(client, workspace, "bad"), /Invalid/);
});

test("campaign report declines an unconfirmed snapshot, capability projection, or count", async () => {
  for (const row of [
    { ...report, campaign_id: workspace },
    { ...report, as_of: "unknown" },
    { ...report, applications: null },
    { ...report, applications: { ...report.applications, total: 2 } },
    { ...report, deliverables: { total: 0, not_started: 0, submitted: 0, in_review: 0, revision_requested: 0, approved: 0 } },
    { ...report, verified_post_links: { total: 1, tiktok: 1, instagram: 0, youtube: 0, published_after_deadline: 2 } },
  ]) await assert.rejects(loadBrandCampaignReport(mock(row), workspace, campaign), /not confirmed/);
});

test("campaign report distinguishes denied access from a failed read", async () => {
  const denied = { code: "42501", message: "brand_campaign_report_unavailable" };
  const missing = { code: "PGRST202" };
  assert.equal(brandCampaignReportDenied(denied), true);
  assert.equal(brandCampaignReportDenied(missing), false);
  await assert.rejects(loadBrandCampaignReport({ rpc: async () => ({ error: denied }) }, workspace, campaign),
    (cause) => cause === denied);
});
