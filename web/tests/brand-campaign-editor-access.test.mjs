import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import {
  brandCampaignEditorMode, delegatedEditorSnapshot, preserveDelegatedDraftFields,
} from "../src/lib/brand-campaign-editor-access.ts";
import { findAssignedBrandCampaignSummary } from "../src/lib/supabase/brand-campaign-summaries.ts";
import { saveCampaignDraft } from "../src/lib/supabase/campaigns.ts";

const workspace = "10000000-0000-4000-8000-000000000001";
const otherWorkspace = "10000000-0000-4000-8000-000000000002";
const campaign = "20000000-0000-4000-8000-000000000001";
const requestId = "30000000-0000-4000-8000-000000000001";
const editor = {
  campaign_id: campaign, campaign_type: "meta_ads", campaign_state: "draft",
  view_campaigns_visible: true, edit_campaigns_visible: true, budget_visible: false,
  updated_at: "2026-11-25T12:20:20.123451Z", latest_version: 3,
  applicant_count: 0, pending_review_count: 0,
};

test("owners, assigned editors, and viewers receive different edit access", () => {
  assert.equal(brandCampaignEditorMode(true, "ugc", "draft"), "owner");
  assert.equal(brandCampaignEditorMode(false, "meta_ads", "draft", editor), "assigned");
  assert.equal(brandCampaignEditorMode(false, "tiktok_shop", "paused", { ...editor, campaign_type: "tiktok_shop" }), "assigned");
  assert.equal(brandCampaignEditorMode(false, "ugc", "draft", { ...editor, campaign_type: "ugc" }), null,
    "older backends do not advertise delegated UGC saves");
  const ugcAssignment = { ...editor, campaign_type: "ugc", edit_ugc_creator_requirements_visible: true };
  assert.equal(brandCampaignEditorMode(false, "ugc", "draft", ugcAssignment), "assigned");
  assert.equal(brandCampaignEditorMode(false, "ugc", "draft", { ...ugcAssignment, edit_campaigns_visible: false }),
    null, "writer availability cannot replace the exact edit grant");
  assert.equal(brandCampaignEditorMode(false, "meta_ads", "draft", { ...editor, edit_campaigns_visible: false }), null);
  assert.equal(brandCampaignEditorMode(false, "meta_ads", "draft", { ...editor, view_campaigns_visible: undefined }), null);
  assert.equal(brandCampaignEditorMode(false, "tiktok_shop", "draft", editor), null);
  assert.equal(brandCampaignEditorMode(false, "meta_ads", "draft", null), null);
  assert.equal(brandCampaignEditorMode(true, "meta_ads", "archived", editor), null);
});

test("assignment checks locate only the exact campaign, even beyond the first page", async () => {
  const first = Array.from({ length: 50 }, (_, index) => ({
    ...editor, campaign_id: `90000000-0000-4000-8000-${String(50 - index).padStart(12, "0")}`,
    updated_at: "2026-11-25T12:20:20.123452Z",
  }));
  const calls = [];
  const client = { async rpc(name, args) {
    assert.equal(name, "list_brand_campaign_summaries");
    calls.push(args);
    if (args.p_workspace_id !== workspace) return { data: [], error: null };
    return { data: args.p_before_id ? [editor] : first, error: null };
  } };
  assert.equal(await findAssignedBrandCampaignSummary(client, workspace, campaign), editor);
  assert.deepEqual(calls[1], { p_workspace_id: workspace, p_before_id: first.at(-1).campaign_id,
    p_before_at: first.at(-1).updated_at, p_limit: 50 });
  assert.equal(await findAssignedBrandCampaignSummary(client, otherWorkspace, campaign), null);
  assert.equal(await findAssignedBrandCampaignSummary(client, workspace, requestId), null);
  const legacy = { async rpc() { return { error: null, data: [{ ...editor, view_campaigns_visible: undefined }] }; } };
  assert.equal(await findAssignedBrandCampaignSummary(legacy, workspace, campaign), null);
});

const version = {
  version: 3, flat_pay_minor: 25000, currency_code: "CAD", commission_terms: "12%",
  product_terms: "Keep the sample", reimbursement_terms: "Receipts required",
};
const base = { campaign: { id: campaign, brand_workspace_id: workspace }, version };
const draft = { campaignId: campaign, expectedVersion: 3, requestId,
  content: { title: "Updated brief", flatPayMinor: 1, currencyCode: "USD", commissionTerms: "Override" } };

test("delegated Meta Ads drafts preserve the exact server-side commercial terms through the existing save RPC", async () => {
  const snapshot = { ...base, kind: "meta_ads", details: { creative_scope: "Demo",
    planned_ad_budget_minor: 300000, ad_budget_currency_code: "CAD", usage_terms: "Three months" } };
  const input = { ...draft, kind: "meta_ads", plannedAdBudgetMinor: 1, adBudgetCurrencyCode: "USD" };
  const safeSnapshot = delegatedEditorSnapshot(snapshot);
  assert.equal(safeSnapshot.version.flat_pay_minor, null);
  assert.equal(safeSnapshot.version.commission_terms, null);
  assert.equal(safeSnapshot.details.planned_ad_budget_minor, null);
  assert.equal(safeSnapshot.details.creative_scope, "Demo");
  const protectedDraft = preserveDelegatedDraftFields(workspace, input, snapshot);
  assert.deepEqual(protectedDraft, preserveDelegatedDraftFields(workspace, input, snapshot),
    "retrying against the original expected version produces the same payload");
  assert.equal(await saveCampaignDraft({ async rpc(name, args) {
    assert.equal(name, "save_meta_ads_campaign_draft_with_account_requirements");
    assert.equal(args.p_title, "Updated brief");
    assert.equal(args.p_flat_pay_minor, 25000);
    assert.equal(args.p_currency_code, "CAD");
    assert.equal(args.p_planned_ad_budget_minor, 300000);
    assert.equal(args.p_ad_budget_currency_code, "CAD");
    assert.equal(args.p_commission_terms, "12%");
    assert.equal(args.p_expected_version, 3);
    assert.equal(args.p_request_id, requestId);
    return { data: 4, error: null };
  } }, protectedDraft), 4);
  assert.equal(preserveDelegatedDraftFields(otherWorkspace, input, snapshot), null);
  assert.equal(preserveDelegatedDraftFields(workspace, { ...input, expectedVersion: 4 }, snapshot), null);
  assert.equal(preserveDelegatedDraftFields(workspace, { ...input, kind: "ugc" }, snapshot), null);
});

test("delegated Shop drafts keep registered product images without passing the file paths to the editor", () => {
  const snapshot = { ...base, kind: "tiktok_shop",
    productImages: [{ position: 1, storage_path: "campaign-shop-media/original.webp" }] };
  const input = { ...draft, kind: "tiktok_shop", productImagePaths: ["untrusted.webp"] };
  assert.deepEqual(delegatedEditorSnapshot(snapshot).productImages, []);
  const saved = preserveDelegatedDraftFields(workspace, input, snapshot);
  assert.deepEqual(saved.productImagePaths, ["campaign-shop-media/original.webp"]);
  assert.equal(saved.content.productTerms, "Keep the sample");
  assert.equal(saved.content.reimbursementTerms, "Receipts required");
});

test("delegated UGC saves preserve compensation and include the edited Creator account rules", async () => {
  const snapshot = { ...base, kind: "ugc" };
  const input = {
    ...draft, kind: "ugc", creatorAccountSetup: "existing_account", followerMinimum: 500,
    accountAgeMinimum: "3_months", requiredPlatform: "instagram",
  };
  assert.equal(delegatedEditorSnapshot(snapshot).version.flat_pay_minor, null);
  const protectedDraft = preserveDelegatedDraftFields(workspace, input, snapshot);
  assert.equal(await saveCampaignDraft({ async rpc(name, args) {
    assert.equal(name, "save_ugc_campaign_draft_with_creator_requirements");
    assert.equal(args.p_request_id, requestId);
    assert.equal(args.p_expected_version, 3);
    assert.equal(args.p_flat_pay_minor, 25000);
    assert.equal(args.p_currency_code, "CAD");
    assert.equal(args.p_creator_account_setup, "existing_account");
    assert.equal(args.p_follower_minimum, 500);
    assert.equal(args.p_account_age_minimum, "3_months");
    return { data: 4, error: null };
  } }, protectedDraft), 4);
});

test("web entry points use the same edit mode and protect owner actions", async () => {
  const [route, action, screen, index, overview, desk] = await Promise.all([
    "../src/app/brand/campaigns/[id]/edit/page.tsx",
    "../src/app/brand/campaigns/[id]/edit/actions.ts",
    "../src/components/brand/brand-campaign-editor.tsx",
    "../src/components/brand/brand-campaigns.tsx",
    "../src/app/brand/campaigns/[id]/page.tsx",
    "../src/components/desks/desk-views.tsx",
  ].map((path) => readFile(new URL(path, import.meta.url), "utf8")));
  assert.match(route, /membership\.data\.revoked_at !== null\) notFound/);
  assert.match(route, /snapshot\.campaign\.brand_workspace_id !== resume\.workspaceId/);
  assert.match(route, /if \(!editMode\) notFound/);
  assert.match(route, /snapshot=\{editMode === "owner" \? snapshot : delegatedEditorSnapshot\(snapshot\)\}/);
  assert.match(action, /data\.user\?\.id !== userId\.toLowerCase\(\)\) return \{ code: "42501" \}/);
  assert.match(action, /findAssignedBrandCampaignSummary\(client, workspaceId, input\.campaignId\)/);
  assert.match(action, /await saveCampaignDraft\(client, protectedDraft\)/);
  assert.match(screen, /const showPublication = workspaceOwner && publicationState\.canShowPublication/);
  assert.match(screen, /workspaceOwner && published && !inviteOnly && <BrandCampaignIntakeControl/);
  assert.match(index, /workspaceOwner && currentWorkspace && <section className="brand-campaigns__launch"/);
  assert.match(index, /\{editMode && <Link className="brand-campaigns__edit-link"/);
  assert.match(overview, /const canEdit = Boolean\(brandCampaignEditorMode\(/);
  assert.match(desk, /brandCampaignEditorMode\(workspaceOwner, campaign\.campaign_type, campaign\.campaign_state, campaign\) !== null/);
});
