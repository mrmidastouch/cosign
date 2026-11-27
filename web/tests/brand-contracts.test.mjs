import assert from "node:assert/strict";
import { test } from "node:test";
import {
  getBrandContractCard,
  listBrandContractCards,
  saveBrandContractDraftTerms,
} from "../src/lib/supabase/brand-contracts.ts";
import { createOwnerRpcClient, OWNER_ID } from "./helpers/mock-owner-rpc.mjs";

const workspaceId = "11111111-1111-4111-8111-111111111111";
const dealId = "22222222-2222-4222-8222-222222222222";
const creatorId = "33333333-3333-4333-8333-333333333333";
const acceptedAt = "2026-09-25T12:00:00.000Z";
const card = (overrides = {}) => ({
  deal_id: dealId,
  creator_profile_id: creatorId,
  creator_handle: "creator_one",
  creator_display_name: "Creator One",
  campaign_kind: "ugc",
  campaign_title: "Fall product launch",
  flat_pay_minor: 125000,
  currency_code: "USD",
  commission_terms: null,
  deliverables_summary: "Two product videos",
  due_at: null,
  deal_stage: "contract_pending",
  contract_version: 1,
  contract_state: "draft_generated",
  payment_schedule: null,
  additional_terms: null,
  accepted_at: acceptedAt,
  ...overrides,
});

test("direct Brand contract lookup uses the owner, workspace, and exact deal", async () => {
  const harness = createOwnerRpcClient(() => ({ data: [card()] }));
  assert.deepEqual(await getBrandContractCard(harness.client, OWNER_ID, workspaceId, dealId.toUpperCase()), card());
  assert.deepEqual(harness.calls[0], { name: "get_brand_contract_card", token: harness.token,
    args: { p_workspace_id: workspaceId, p_deal_id: dealId } });

  const missing = createOwnerRpcClient(() => ({ data: [] }));
  assert.equal(await getBrandContractCard(missing.client, OWNER_ID, workspaceId, dealId), null);
  const mismatch = createOwnerRpcClient(() => ({ data: [card({ deal_id: creatorId })] }));
  await assert.rejects(getBrandContractCard(mismatch.client, OWNER_ID, workspaceId, dealId), /not confirmed/);
});

test("Brand contract reader validates and cursor-paginates safe cards", async () => {
  const harness = createOwnerRpcClient(() => ({ data: [card(), card({
    deal_id: "44444444-4444-4444-8444-444444444444",
  })] }));
  const page = await listBrandContractCards(harness.client, OWNER_ID, workspaceId, null, 1);
  assert.deepEqual(page.contracts, [card()]);
  assert.deepEqual(page.nextCursor, { acceptedAt, dealId });
  assert.deepEqual(harness.calls[0], { name: "list_brand_contract_cards", token: harness.token,
    args: {
      p_workspace_id: workspaceId, p_before_at: null, p_before_id: null, p_limit: 2,
    } });
  await listBrandContractCards(harness.client, OWNER_ID, workspaceId, page.nextCursor);
  assert.deepEqual(harness.calls[1].args, {
    p_workspace_id: workspaceId, p_before_at: acceptedAt,
    p_before_id: dealId, p_limit: 21,
  });
});

test("Brand contract reader rejects invalid requests and malformed server data", async () => {
  const invalid = createOwnerRpcClient(() => ({ data: [card({ contract_version: 0 })] }));
  await assert.rejects(listBrandContractCards(invalid.client, OWNER_ID, "bad"), /Invalid/);
  await assert.rejects(listBrandContractCards(invalid.client, OWNER_ID, workspaceId, null, 50), /Invalid/);
  await assert.rejects(listBrandContractCards(invalid.client, OWNER_ID, workspaceId, {
    acceptedAt, dealId: "bad",
  }), /Invalid/);
  assert.equal(invalid.calls.length, 0);
  await assert.rejects(listBrandContractCards(invalid.client, OWNER_ID, workspaceId), /not confirmed/);
  assert.equal(invalid.calls.length, 1);
  const offline = createOwnerRpcClient(() => { throw new Error("offline"); });
  await assert.rejects(listBrandContractCards(offline.client, OWNER_ID, workspaceId),
    (cause) => cause?.message?.includes("offline"));
});

test("Brand draft save passes the version and idempotency key and validates the reply", async () => {
  const harness = createOwnerRpcClient(() => ({ data: [{
      deal_id: dealId, contract_version: 2, contract_state: "draft_generated",
      payment_schedule: "monthly", additional_terms: "Film two launch videos.",
    }] }));
  const version = await saveBrandContractDraftTerms(
    harness.client, OWNER_ID, dealId.toUpperCase(), 1,
    "55555555-5555-4555-8555-555555555555",
    { paymentSchedule: "monthly", additionalTerms: "  Film two launch videos.  " },
  );
  assert.equal(version, 2);
  assert.deepEqual(harness.calls[0], {
    name: "save_brand_contract_draft_terms",
    token: harness.token,
    args: {
      p_deal_id: dealId, p_expected_version: 1,
      p_request_id: "55555555-5555-4555-8555-555555555555",
      p_payment_schedule: "monthly",
      p_additional_terms: "Film two launch videos.",
    },
  });
  await assert.rejects(saveBrandContractDraftTerms(
    harness.client, OWNER_ID, dealId, 1, "55555555-5555-4555-8555-555555555555",
    { paymentSchedule: "weekly", additionalTerms: "" },
  ), /not confirmed/);
  const offline = createOwnerRpcClient(() => { throw new Error("offline"); });
  await assert.rejects(saveBrandContractDraftTerms(
    offline.client, OWNER_ID,
    dealId, 1, "55555555-5555-4555-8555-555555555555",
    { paymentSchedule: "monthly", additionalTerms: "" },
  ), (cause) => cause?.message?.includes("offline"));
});

test("Brand installment plans use the exact owner-scoped draft RPC and validate every receipt row", async () => {
  const requestId = "55555555-5555-4555-8555-555555555555";
  const paymentInstallments = [
    { sequence: 1, due_on: "2028-01-31", amount_minor: 6000, deliverable_ids: [creatorId] },
    { sequence: 2, due_on: "2028-02-29", amount_minor: 6501, deliverable_ids: [creatorId] },
  ];
  const row = { deal_id: dealId, contract_version: 2, contract_state: "draft_generated",
    payment_schedule: "monthly", additional_terms: null, payment_installments: paymentInstallments };
  const input = { paymentSchedule: "monthly", additionalTerms: "", paymentInstallments };
  const harness = createOwnerRpcClient(() => ({ data: [row] }));
  assert.equal(await saveBrandContractDraftTerms(harness.client, OWNER_ID, dealId, 1, requestId, input), 2);
  assert.deepEqual(harness.calls[0], {
    name: "save_brand_contract_draft_payment_plan", token: harness.token,
    args: { p_deal_id: dealId, p_expected_version: 1, p_request_id: requestId,
      p_payment_schedule: "monthly", p_additional_terms: "", p_payment_installments: paymentInstallments },
  });
  const mismatch = createOwnerRpcClient(() => ({ data: [{
    ...row, payment_installments: [paymentInstallments[0], { ...paymentInstallments[1], amount_minor: 6500 }],
  }] }));
  await assert.rejects(saveBrandContractDraftTerms(mismatch.client, OWNER_ID, dealId, 1, requestId, input), /not confirmed/);
});

test("Brand draft save rejects malformed local input before making a request", async () => {
  const harness = createOwnerRpcClient(() => ({ data: [] }));
  await assert.rejects(saveBrandContractDraftTerms(
    harness.client, OWNER_ID, "bad", 0, "bad", { paymentSchedule: "monthly", additionalTerms: "" },
  ), /Invalid/);
  await assert.rejects(saveBrandContractDraftTerms(
    harness.client, OWNER_ID, dealId, 1, "55555555-5555-4555-8555-555555555555",
    { paymentSchedule: "monthly", additionalTerms: "x".repeat(5001) },
  ), /Invalid/);
  assert.equal(harness.calls.length, 0);
});

test("Brand draft RPC stays on the initiating token and rejects an account-switched result", async () => {
  const otherOwner = "88888888-8888-4888-8888-888888888888";
  let harness;
  harness = createOwnerRpcClient(() => {
    harness.setUserId(otherOwner);
    return { data: [{
      deal_id: dealId, contract_version: 2, contract_state: "draft_generated",
      payment_schedule: "monthly", additional_terms: null,
    }] };
  });
  await assert.rejects(saveBrandContractDraftTerms(
    harness.client, OWNER_ID, dealId, 1, "55555555-5555-4555-8555-555555555555",
    { paymentSchedule: "monthly", additionalTerms: "" },
  ), (error) => error?.name === "OwnerSessionMismatchError");
  assert.equal(harness.calls[0].token, harness.token);

  const wrongOwner = createOwnerRpcClient(() => ({ data: [] }), otherOwner);
  await assert.rejects(listBrandContractCards(wrongOwner.client, OWNER_ID, workspaceId),
    (error) => error?.name === "OwnerSessionMismatchError");
  assert.equal(wrongOwner.calls.length, 0);
});
