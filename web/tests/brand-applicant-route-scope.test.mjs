import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import {
  applicantBriefConfirmedForDecision, loadBrandApplicantAccess, loadBrandApplicantBrief,
  loadBrandApplicantCampaignHeading,
} from "../src/lib/supabase/brand-applicants.ts";

const listRoute = await readFile(new URL(
  "../src/app/brand/campaigns/[id]/applicants/page.tsx", import.meta.url,
), "utf8");
const detailRoute = await readFile(new URL(
  "../src/app/brand/campaigns/[id]/applicants/[applicationId]/page.tsx", import.meta.url,
), "utf8");

test("applicant review state is isolated by account, workspace, campaign, brief and budget permission", () => {
  assert.match(listRoute,
    /<BrandApplicants key=\{`\$\{data\.user\.id\}:\$\{workspace\}:\$\{id\}:\$\{campaignVersion\}:\$\{canViewBudget\}`\}/,
    "a changed identity, Brand workspace, campaign, or published brief remounts the review session");
  assert.match(detailRoute,
    /<BrandApplicants key=\{`\$\{data\.user\.id\}:\$\{workspace\.toLowerCase\(\)\}:\$\{id\.toLowerCase\(\)\}:\$\{applicationId\.toLowerCase\(\)\}:\$\{applicant\.campaign_version\}:\$\{canViewBudget\}`\}/,
    "a deep-linked application is isolated from another identity, workspace, campaign, or application");
});

const workspace = "10000000-0000-4000-8000-000000000001";
const otherWorkspace = "10000000-0000-4000-8000-000000000002";
const campaign = "20000000-0000-4000-8000-000000000001";
const application = "30000000-0000-4000-8000-000000000001";
const user = "40000000-0000-4000-8000-000000000001";
const creator = "50000000-0000-4000-8000-000000000001";

function fixture({ role = "editor", revokedAt = null, review = true, budget = false, assignment = campaign,
  campaignWorkspace = workspace, actor = user } = {}) {
  const reads = [];
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: actor } }, error: null }) },
    async rpc(name, args) {
      reads.push({ name, args });
      if (name === "list_brand_campaign_summaries") return { error: null, data: [{
        campaign_id: assignment, view_campaigns_visible: true, review_applications_visible: review,
        budget_visible: budget, updated_at: "2026-11-23T12:00:00Z", applicant_count: 1,
        pending_review_count: 1, latest_version: 4,
      }] };
      if (name === "get_campaign_version_financial_terms") {
        assert.deepEqual(args, { p_campaign_id: campaign, p_campaign_version: 1 });
        return { error: null, data: [{
          campaign_id: campaign, campaign_version: 1, flat_pay_minor: 12500, currency_code: "USD",
          commission_terms: "Commission", product_terms: null, reimbursement_terms: "Receipts",
          planned_ad_budget_minor: 40000, ad_budget_currency_code: "USD",
        }] };
      }
      assert.equal(name, "get_brand_applicant");
      assert.deepEqual(args, { p_campaign_id: campaign, p_application_id: application });
      return { error: null, data: [{ application_id: application, campaign_id: campaign, campaign_version: 1,
        application_state: "submitted", creator_profile_id: creator, submitted_at: "2026-11-01T12:00:00Z",
        pitch: null, creator_handle: null, creator_display_name: null, creator_avatar_path: null,
        creator_bio: null, creator_experience: null, creator_niches: null, creator_signature: null,
        creator_work_example_urls: null, selected_accounts: [],
      }] };
    },
    from(table) {
      const fields = {};
      const query = {
        select(columns) { reads.push({ table, columns, fields }); return query; },
        eq(field, value) { fields[field] = value; return query; },
        async order() { return { data: [], error: null }; },
        async maybeSingle() {
          let data;
          switch (table) {
            case "brand_memberships":
              assert.equal(fields.user_id, user);
              data = { role, revoked_at: revokedAt };
              break;
            case "campaigns":
              assert.equal(fields.id, campaign);
              assert.equal(fields.brand_workspace_id, workspace);
              data = { id: campaign, brand_workspace_id: campaignWorkspace, kind: "meta_ads", published_version: 4 };
              break;
            case "campaign_versions":
              assert.deepEqual(fields, { campaign_id: campaign, version: 1 });
              data = { campaign_id: campaign, version: 1, kind: "meta_ads", title: "Applied brief", brief: "Original brief",
                due_at: null, deliverable_items: [], required_two_account_platforms: [],
                flat_pay_minor: 12500, currency_code: "USD", commission_terms: "Commission", product_terms: null,
                reimbursement_terms: "Receipts" };
              break;
            case "campaign_meta_ads_details":
              data = { creative_scope: "Original scope", planned_ad_budget_minor: 40000,
                ad_budget_currency_code: "USD", usage_terms: null };
              break;
            default: throw new Error(`Unexpected table ${table}`);
          }
          return { data, error: null };
        },
      };
      return query;
    },
  };
  return { client, reads };
}

test("both applicant routes require live owner or exact delegated review permission before reading briefs", async () => {
  assert.match(listRoute, /loadBrandApplicantAccess\(client, data\.user\.id, workspace, id\)[\s\S]*?if \(!access[^)]*\) notFound\(\)[\s\S]*?loadBrandApplicantCampaignHeading\(client, id, campaignVersion, canViewBudget\)/);
  assert.match(detailRoute, /loadBrandApplicantAccess\(client, data\.user\.id, workspace, id\)[\s\S]*?if \(!access\) notFound\(\)[\s\S]*?getBrandApplicantDetail\(client, id, applicationId\)/);
  assert.match(detailRoute, /loadBrandApplicantCampaignHeading\(client, id, applicant\.campaign_version, canViewBudget\)/);

  const owned = fixture({ role: "owner" });
  assert.equal((await loadBrandApplicantAccess(owned.client, user, workspace, campaign)).canViewBudget, true);
  assert.equal(owned.reads.some((read) => read.name === "list_brand_campaign_summaries"), false);

  const delegated = fixture();
  assert.equal((await loadBrandApplicantAccess(delegated.client, user, workspace, campaign)).canViewBudget, false);
  const reviewAndBudget = fixture({ budget: true });
  assert.equal((await loadBrandApplicantAccess(reviewAndBudget.client, user, workspace, campaign)).canViewBudget, true);

  for (const options of [
    { review: false, budget: true }, { assignment: creator },
    { role: "owner", campaignWorkspace: otherWorkspace },
    { role: "owner", revokedAt: "2026-11-24T12:00:00Z" },
  ]) {
    const denied = fixture(options);
    assert.equal(await loadBrandApplicantAccess(denied.client, user, workspace, campaign), null);
    await assert.rejects(loadBrandApplicantBrief(denied.client, campaign, workspace, application, 1, user), { code: "42501" });
    assert.equal(denied.reads.some((read) => read.table === "campaign_versions" || read.name === "get_brand_applicant"), false);
  }
});

test("the mounted queue and applicant deep link recheck the permissions that opened them", () => {
  for (const route of [listRoute, detailRoute]) {
    assert.match(route,
      /<BrandCampaignAccessBoundary\b[\s\S]*?workspaceOwner=\{workspaceOwner\} canReview canViewBudget=\{canViewBudget\}[\s\S]*?<BrandApplicants\b[\s\S]*?canViewBudget=\{canViewBudget\}[\s\S]*?<\/BrandCampaignAccessBoundary>/);
  }
});

test("assigned reviewers can use an earlier pinned brief while budget columns stay unread", async () => {
  const { client, reads } = fixture();
  const access = await loadBrandApplicantAccess(client, user, workspace, campaign);
  assert.equal(access.campaign.published_version, 4);
  const heading = await loadBrandApplicantCampaignHeading(client, campaign, 1, access.canViewBudget);
  assert.equal(heading.title, "Applied brief");
  assert.equal(heading.compensation, null);
  const brief = await loadBrandApplicantBrief(client, campaign, workspace, application, 1, user);
  assert.equal(applicantBriefConfirmedForDecision(brief, "ready", campaign, 1), true);
  assert.equal(applicantBriefConfirmedForDecision(brief, "ready", campaign, 4), false);
  assert.equal(brief.flat_pay_minor, null);
  assert.equal(brief.meta_ads.planned_ad_budget_minor, null);
  assert.equal(brief.meta_ads.creative_scope, "Original scope");
  assert.equal(reads.some((read) => /flat_pay_minor|planned_ad_budget_minor/.test(read.columns ?? "")), false);
});

test("budget-authorized reviewers retain commercial terms and actor mismatches stop before any reads", async () => {
  const { client } = fixture({ budget: true });
  const heading = await loadBrandApplicantCampaignHeading(client, campaign, 1, true);
  assert.match(heading.compensation, /\$125\.00 flat fee/);
  const brief = await loadBrandApplicantBrief(client, campaign, workspace, application, 1, user);
  assert.equal(brief.can_view_budget, true);
  assert.equal(brief.flat_pay_minor, 12500);
  assert.equal(brief.meta_ads.planned_ad_budget_minor, 40000);
  const changedActor = fixture({ actor: creator, budget: true });
  await assert.rejects(loadBrandApplicantBrief(changedActor.client, campaign, workspace, application, 1, user), { code: "42501" });
  assert.deepEqual(changedActor.reads, []);
});

test("the pinned brief verifies the captured owner token before scoped reads", async () => {
  const { client, reads } = fixture();
  let checkedToken;
  client.auth.getUser = async (token) => {
    checkedToken = token;
    return { data: { user: { id: user } }, error: null };
  };
  const brief = await loadBrandApplicantBrief(client, campaign, workspace, application, 1, user, true, "captured-token");
  assert.equal(checkedToken, "captured-token");
  assert.equal(brief.campaign_version, 1);
  assert.ok(reads.length > 0);
});

test("a review opened without budget never fetches financial details into its pinned brief", async () => {
  const { client, reads } = fixture({ budget: true });
  const brief = await loadBrandApplicantBrief(client, campaign, workspace, application, 1, user, false);
  assert.equal(brief.can_view_budget, false);
  assert.equal(brief.flat_pay_minor, null);
  assert.equal(brief.meta_ads.planned_ad_budget_minor, null);
  assert.equal(reads.some(({ name }) => name === "get_campaign_version_financial_terms"), false);
});
