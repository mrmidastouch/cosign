import test from "node:test";
import assert from "node:assert/strict";
import { loadCreatorCompletionNotice, parseCompletionNotice } from "../src/lib/supabase/creator-completion-notice.ts";

const notice = "11111111-1111-4111-8111-111111111111";
const deal = "22222222-2222-4222-8222-222222222222";
const request = "33333333-3333-4333-8333-333333333333";
const target = { notificationId: notice, requestId: request };
const row = { notification_id: notice, deal_id: deal, completion_request_id: request,
  contract_version: 2, approved_at: "2026-12-11T12:00:00Z", payment_blocker: null };
test("completion notice requires both exact identifiers", () => {
  assert.equal(parseCompletionNotice({}), null);
  assert.deepEqual(parseCompletionNotice({ completionNotice: notice.toUpperCase(), completionRequest: request }), target);
  assert.throws(() => parseCompletionNotice({ completionNotice: notice }), /Invalid/);
  assert.throws(() => parseCompletionNotice({ completionNotice: [notice], completionRequest: request }), /Invalid/);
});
test("approval reader accepts only the exact owner-authorized record", async () => {
  let args;
  const client = { rpc: async (name, values) => { args = { name, values }; return { data: [row], error: null }; } };
  assert.deepEqual(await loadCreatorCompletionNotice(client, deal, target), { kind: "verified", record: row });
  assert.deepEqual(args, { name: "get_my_creator_completion_approval_notice_record", values: {
    p_notification_id: notice, p_deal_id: deal, p_completion_request_id: request,
  } });
  for (const changed of [{ deal_id: notice }, { completion_request_id: notice }, { notification_id: request },
    { contract_version: 0 }, { approved_at: "invalid" }, { payment_blocker: "unknown" }]) {
    assert.deepEqual(await loadCreatorCompletionNotice({ rpc: async () => ({ data: [{ ...row, ...changed }], error: null }) }, deal, target), { kind: "unavailable" });
  }
  assert.deepEqual(await loadCreatorCompletionNotice({ rpc: async () => ({ data: [], error: null }) }, deal, target), { kind: "unavailable" });
  assert.deepEqual(await loadCreatorCompletionNotice({ rpc: async () => ({ data: [row, row], error: null }) }, deal, target), { kind: "unavailable" });
  const blocked = { ...row, payment_blocker: "unsupported_contract_payment_terms" };
  assert.deepEqual(await loadCreatorCompletionNotice({ rpc: async () => ({ data: [blocked], error: null }) }, deal, target), { kind: "verified", record: blocked });
  assert.deepEqual(await loadCreatorCompletionNotice({ rpc: async () => ({ data: null, error: { code: "network" } }) }, deal, target), { kind: "retry" });
});
