import assert from "node:assert/strict";
import { test } from "node:test";
import {
  BrandContractTemplateSaveSession,
  listBrandContractTemplates,
  saveBrandContractTemplate,
} from "../src/lib/supabase/brand-contracts.ts";

const workspaceId = "11111111-1111-4111-8111-111111111111";
const templateId = "22222222-2222-4222-8222-222222222222";
const requestId = "33333333-3333-4333-8333-333333333333";
const updatedAt = "2026-09-26T12:00:00.000Z";
const template = (overrides = {}) => ({
  template_id: templateId,
  name: "UGC monthly",
  campaign_kind: "ugc",
  payment_schedule: "monthly",
  additional_terms: "Send the final link by the due date.",
  version: 1,
  created_at: updatedAt,
  updated_at: updatedAt,
  ...overrides,
});
const input = {
  name: "UGC monthly",
  campaignKind: "ugc",
  paymentSchedule: "monthly",
  additionalTerms: " Send the final link by the due date. ",
};

test("Brand template reader validates and cursor-paginates safe rows", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [template(), template({
      template_id: "44444444-4444-4444-8444-444444444444",
    })], error: null };
  } };
  const page = await listBrandContractTemplates(client, workspaceId, null, 1);
  assert.deepEqual(page.templates, [template()]);
  assert.deepEqual(page.nextCursor, { updatedAt, templateId });
  assert.deepEqual(calls[0], { name: "list_brand_contract_templates", args: {
    p_workspace_id: workspaceId, p_before_at: null, p_before_id: null, p_limit: 2,
  } });
  await listBrandContractTemplates(client, workspaceId, page.nextCursor);
  assert.deepEqual(calls[1].args, {
    p_workspace_id: workspaceId, p_before_at: updatedAt,
    p_before_id: templateId, p_limit: 21,
  });
});

test("Brand template reader rejects malformed requests and server rows", async () => {
  let calls = 0;
  const client = { rpc: async () => {
    calls++;
    return { data: [template({ version: 0 })], error: null };
  } };
  await assert.rejects(listBrandContractTemplates(client, "bad"), /Invalid/);
  await assert.rejects(listBrandContractTemplates(client, workspaceId, null, 50), /Invalid/);
  await assert.rejects(listBrandContractTemplates(client, workspaceId, {
    updatedAt, templateId: "bad",
  }), /Invalid/);
  assert.equal(calls, 0);
  await assert.rejects(listBrandContractTemplates(client, workspaceId), /not confirmed/);
  assert.equal(calls, 1);
  await assert.rejects(listBrandContractTemplates({ rpc: async () => ({
    data: null, error: new Error("offline"),
  }) }, workspaceId), /offline/);
});

test("Brand template limits count Unicode scalar values like PostgreSQL", async () => {
  const accepted = template({
    name: "🧪".repeat(80),
    additional_terms: "🧪".repeat(5000),
  });
  const client = { rpc: async () => ({ data: [accepted], error: null }) };
  const page = await listBrandContractTemplates(client, workspaceId);
  assert.deepEqual(page.templates, [accepted]);
  const oversized = { rpc: async () => ({
    data: [template({ name: "🧪".repeat(81) })], error: null,
  }) };
  await assert.rejects(listBrandContractTemplates(oversized, workspaceId), /not confirmed/);
});

test("Brand template save validates server confirmation and normalized input", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [template()], error: null };
  } };
  const result = await saveBrandContractTemplate(client, workspaceId, {
    templateId: null, expectedVersion: 0, requestId, input,
  });
  assert.deepEqual(result, template());
  assert.deepEqual(calls[0], { name: "save_brand_contract_template", args: {
    p_workspace_id: workspaceId, p_template_id: null, p_expected_version: 0,
    p_request_id: requestId, p_name: "UGC monthly", p_campaign_kind: "ugc",
    p_payment_schedule: "monthly",
    p_additional_terms: "Send the final link by the due date.",
  } });
  await assert.rejects(saveBrandContractTemplate(client, workspaceId, {
    templateId, expectedVersion: 1, requestId, input,
  }), /not confirmed/);
  await assert.rejects(saveBrandContractTemplate({ rpc: async () => ({
    data: null, error: new Error("offline"),
  }) }, workspaceId, {
    templateId: null, expectedVersion: 0, requestId, input,
  }), /offline/);
});

test("Brand template save rejects local validation failures without an RPC", async () => {
  let calls = 0;
  const client = { rpc: async () => { calls++; return { data: [], error: null }; } };
  await assert.rejects(saveBrandContractTemplate(client, "bad", {
    templateId: null, expectedVersion: 0, requestId, input,
  }), /Invalid/);
  await assert.rejects(saveBrandContractTemplate(client, workspaceId, {
    templateId, expectedVersion: 0, requestId, input,
  }), /Invalid/);
  await assert.rejects(saveBrandContractTemplate(client, workspaceId, {
    templateId: null, expectedVersion: 0, requestId,
    input: { ...input, name: "  " },
  }), /Invalid/);
  await assert.rejects(saveBrandContractTemplate(client, workspaceId, {
    templateId: null, expectedVersion: 0, requestId,
    input: { ...input, additionalTerms: "x".repeat(5001) },
  }), /Invalid/);
  assert.equal(calls, 0);
});

test("Brand template session retries an uncertain save with the exact request", async () => {
  const sent = [];
  let requestIds = 0;
  const session = new BrandContractTemplateSaveSession(null, 0, async (attempt) => {
    sent.push(structuredClone(attempt));
    if (sent.length === 1) throw new Error("network disconnected after submission");
    return template();
  }, () => { requestIds++; return requestId; });
  await assert.rejects(session.save(input), /network disconnected/);
  assert.equal(session.hasPendingResult, true);
  await assert.rejects(session.save({ ...input, name: "Changed" }), /Resolve the previous/);
  assert.deepEqual(await session.retryPending(), template());
  assert.equal(session.hasPendingResult, false);
  assert.equal(requestIds, 1);
  assert.deepEqual(sent[0], sent[1]);
});

test("Brand template session rejects invalid local input without locking the editor", async () => {
  let requestIds = 0;
  const session = new BrandContractTemplateSaveSession(null, 0, async () => template(), () => {
    requestIds++;
    return requestId;
  });
  await assert.rejects(session.save({ ...input, name: "   " }), /Invalid/);
  assert.equal(session.hasPendingResult, false);
  assert.equal(requestIds, 0);
  assert.deepEqual(await session.save(input), template());
  assert.equal(requestIds, 1);
});

test("Brand template session releases an attempt after definitive stale-version rejection", async () => {
  const sent = [];
  let next = 0;
  const session = new BrandContractTemplateSaveSession(templateId, 1, async (attempt) => {
    sent.push(attempt);
    if (sent.length === 1) throw Object.assign(new Error("stale"), { code: "40001" });
    return template({ version: 2, name: "UGC monthly v2" });
  }, () => `55555555-5555-4555-8555-${String(++next).padStart(12, "0")}`);
  await assert.rejects(session.save(input), /stale/);
  assert.equal(session.hasPendingResult, false);
  const result = await session.save({ ...input, name: "UGC monthly v2" });
  assert.equal(result.version, 2);
  assert.notEqual(sent[0].requestId, sent[1].requestId);
});
