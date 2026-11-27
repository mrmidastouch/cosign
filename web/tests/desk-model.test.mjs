import test from "node:test";
import assert from "node:assert/strict";
import { brandDeskPriorities, creatorDeskNextStep, deskEntryDestination, deskRetryTarget } from "../src/lib/desks/desk-model.ts";

const deal = (deal_stage, overrides = {}) => ({
  deal_id: "d89b9a92-0956-4ea3-9a31-40c45f55fa05",
  campaign_id: "72193704-9e86-4e1c-afec-73cf27ec72d4",
  campaign_version: 1,
  accepted_at: "2026-09-25T12:00:00Z",
  deal_stage,
  deal_origin: "campaign_application",
  campaign_type: "ugc",
  title: "Autumn launch",
  brand_profile_id: "70837b54-9de8-4c61-9070-2505f67bc509",
  brand_handle: "northstar",
  brand_display_name: "Northstar",
  brand_avatar_path: null,
  ...overrides,
});

const campaign = (overrides = {}) => ({
  campaign_id: "72193704-9e86-4e1c-afec-73cf27ec72d4",
  campaign_type: "ugc",
  visibility: "public",
  campaign_state: "published",
  application_intake: "open",
  applications_close_at: null,
  latest_version: 2,
  published_version: 1,
  updated_at: "2026-09-25T12:00:00Z",
  title: "Autumn launch",
  latest_draft_title: null,
  deliverables_summary: null,
  flat_pay_minor: null,
  currency_code: null,
  commission_terms: null,
  product_terms: null,
  reimbursement_terms: null,
  applicant_count: 0,
  pending_review_count: 0,
  ...overrides,
});

test("Creator next step prioritizes work in progress and only links to an enabled route", () => {
  const result = creatorDeskNextStep([
    deal("contract_pending", { deal_id: "d89b9a92-0956-4ea3-9a31-40c45f55fa06" }),
    deal("in_progress"),
  ], { dealsReady: false, workspaceReady: false, boardReady: true });
  assert.equal(result.title, "Continue Autumn launch");
  assert.equal(result.href, null);
});

test("completed onboarding links only to the enabled role-specific Desk", () => {
  assert.equal(deskEntryDestination("creator", { creator: true, brand: false }), "/app/creator/desk");
  assert.equal(deskEntryDestination("brand", { creator: false, brand: true }), "/app/brand/desk");
  assert.equal(deskEntryDestination("brand", { creator: true, brand: false }), null);
});

test("Brand Desk retry retains the selected workspace while Creator retry stays role scoped", () => {
  const workspaceId = "8e5f58cf-5abc-44b6-a018-6a48a53743b0";
  assert.deepEqual(deskRetryTarget("brand", workspaceId), {
    action: "/app/brand/desk", workspaceId,
  });
  assert.deepEqual(deskRetryTarget("brand"), {
    action: "/app/brand/desk", workspaceId: null,
  });
  assert.deepEqual(deskRetryTarget("creator", workspaceId), {
    action: "/app/creator/desk", workspaceId: null,
  });
});

test("Creator empty Desk offers the Board only when the Board route is enabled", () => {
  assert.equal(creatorDeskNextStep([], {
    dealsReady: false, workspaceReady: false, boardReady: true,
  }).href, "/board");
  assert.equal(creatorDeskNextStep([], {
    dealsReady: false, workspaceReady: false, boardReady: false,
  }).href, null);
});

test("Creator Desk describes an unsent agreement without implying a delayed feature", () => {
  const result = creatorDeskNextStep([deal("contract_pending")], {
    dealsReady: true, workspaceReady: true, boardReady: true,
  });
  assert.equal(result.title, "Agreement for Autumn launch not sent yet");
  assert.equal(result.stateLabel, "Waiting on Brand");
  assert.equal(result.detail, "Northstar has not sent the terms. You don’t need to do anything yet.");
  assert.equal(result.href, "/deals");
});

test("Brand priorities include real review counts and drafts, not published campaigns", () => {
  const priorities = brandDeskPriorities([
    campaign({ pending_review_count: 2, applicant_count: 3 }),
    campaign({ campaign_id: "d89b9a92-0956-4ea3-9a31-40c45f55fa06", campaign_state: "draft" }),
    campaign({ campaign_id: "d89b9a92-0956-4ea3-9a31-40c45f55fa07" }),
  ]);
  assert.equal(priorities.length, 2);
  assert.equal(priorities[0].detail, "2 applications need review");
  assert.equal(priorities[0].destination, "applicants");
  assert.equal(priorities[1].detail, "Campaign draft");
});
