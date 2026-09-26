import assert from "node:assert/strict";
import { test } from "node:test";
import {
  listBrandContractCards,
  saveBrandContractDraftTerms,
} from "../src/lib/supabase/brand-contracts.ts";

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

test("Brand contract reader validates and cursor-paginates safe cards", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [card(), card({ deal_id: "44444444-4444-4444-8444-444444444444" })],
      error: null };
  } };
  const page = await listBrandContractCards(client, workspaceId, null, 1);
  assert.deepEqual(page.contracts, [card()]);
  assert.deepEqual(page.nextCursor, { acceptedAt, dealId });
  assert.deepEqual(calls[0], { name: "list_brand_contract_cards", args: {
    p_workspace_id: workspaceId, p_before_at: null, p_before_id: null, p_limit: 2,
  } });
  await listBrandContractCards(client, workspaceId, page.nextCursor);
  assert.deepEqual(calls[1].args, {
    p_workspace_id: workspaceId, p_before_at: acceptedAt,
    p_before_id: dealId, p_limit: 21,
  });
});

test("Brand contract reader rejects invalid requests and malformed server data", async () => {
  let calls = 0;
  const client = { rpc: async () => {
    calls++;
    return { data: [card({ contract_version: 0 })], error: null };
  } };
  await assert.rejects(listBrandContractCards(client, "bad"), /Invalid/);
  await assert.rejects(listBrandContractCards(client, workspaceId, null, 50), /Invalid/);
  await assert.rejects(listBrandContractCards(client, workspaceId, {
    acceptedAt, dealId: "bad",
  }), /Invalid/);
  assert.equal(calls, 0);
  await assert.rejects(listBrandContractCards(client, workspaceId), /not confirmed/);
  assert.equal(calls, 1);
  await assert.rejects(listBrandContractCards({ rpc: async () => ({
    data: null, error: new Error("offline"),
  }) }, workspaceId), /offline/);
});

test("Brand draft save passes the version and idempotency key and validates the reply", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [{
      deal_id: dealId, contract_version: 2, contract_state: "draft_generated",
      payment_schedule: "monthly", additional_terms: "Film two launch videos.",
    }], error: null };
  } };
  const version = await saveBrandContractDraftTerms(
    client, dealId.toUpperCase(), 1,
    "55555555-5555-4555-8555-555555555555",
    { paymentSchedule: "monthly", additionalTerms: "  Film two launch videos.  " },
  );
  assert.equal(version, 2);
  assert.deepEqual(calls[0], {
    name: "save_brand_contract_draft_terms",
    args: {
      p_deal_id: dealId, p_expected_version: 1,
      p_request_id: "55555555-5555-4555-8555-555555555555",
      p_payment_schedule: "monthly",
      p_additional_terms: "Film two launch videos.",
    },
  });
  await assert.rejects(saveBrandContractDraftTerms(
    client, dealId, 1, "55555555-5555-4555-8555-555555555555",
    { paymentSchedule: "weekly", additionalTerms: "" },
  ), /not confirmed/);
  await assert.rejects(saveBrandContractDraftTerms(
    { rpc: async () => ({ data: null, error: new Error("offline") }) },
    dealId, 1, "55555555-5555-4555-8555-555555555555",
    { paymentSchedule: "monthly", additionalTerms: "" },
  ), /offline/);
});

test("Brand draft save rejects malformed local input before making a request", async () => {
  let calls = 0;
  const client = { rpc: async () => { calls++; return { data: [], error: null }; } };
  await assert.rejects(saveBrandContractDraftTerms(
    client, "bad", 0, "bad", { paymentSchedule: "monthly", additionalTerms: "" },
  ), /Invalid/);
  await assert.rejects(saveBrandContractDraftTerms(
    client, dealId, 1, "55555555-5555-4555-8555-555555555555",
    { paymentSchedule: "monthly", additionalTerms: "x".repeat(5001) },
  ), /Invalid/);
  assert.equal(calls, 0);
});
