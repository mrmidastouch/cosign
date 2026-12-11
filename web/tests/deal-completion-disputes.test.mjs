import assert from "node:assert/strict";
import test from "node:test";
import { commitDisputeAction } from "../src/lib/supabase/deal-completion-disputes.ts";

const receiptName = "get_my_deal_completion_dispute_receipt";
const mutateName = "file_deal_completion_dispute";
const action = {
  operation: "file", dealId: "fixture-deal", requestId: "fixture-request",
  deliverableId: "fixture-item", version: 3, reason: "scope_mismatch",
  narrative: "The approved version omitted the agreed opening shot.",
};

test("a committed filing with a lost response is confirmed by its exact receipt", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push([name, args]);
    return name === mutateName
      ? { data: null, error: { code: "", message: "Network response lost" } }
      : { data: [{ dispute_id: "authorized-case" }], error: null };
  } };
  assert.equal(await commitDisputeAction(client, action, false), true);
  assert.deepEqual(calls, [
    [mutateName, {
      p_deal_id: action.dealId, p_expected_stage: "creator_marked_complete",
      p_deliverable_id: action.deliverableId, p_expected_deliverable_version: 3,
      p_reason_code: action.reason, p_statement: action.narrative, p_request_id: action.requestId,
    }],
    [receiptName, { p_deal_id: action.dealId, p_operation: "file", p_request_id: action.requestId }],
  ]);
  calls.length = 0;
  assert.equal(await commitDisputeAction(client, action, true), true);
  assert.deepEqual(calls.map(([name]) => name), [receiptName]);
});

test("retry can resend the same input only after a successful receipt lookup", async () => {
  const noAccess = { code: "42501", message: "deal_completion_dispute_unavailable" };
  let missing = false;
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push([name, args.p_request_id]);
    return name === receiptName
      ? { data: [], error: missing ? null : noAccess }
      : { data: null, error: { code: "", message: "Network response lost" } };
  } };
  await assert.rejects(commitDisputeAction(client, action, true), { code: "42501" });
  assert.deepEqual(calls, [[receiptName, action.requestId]]);
  calls.length = 0;
  missing = true;
  assert.equal(await commitDisputeAction(client, action, true), false);
  assert.deepEqual(calls, [receiptName, mutateName, receiptName].map((name) => [name, action.requestId]));
});
