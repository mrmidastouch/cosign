import assert from "node:assert/strict";
import test from "node:test";
import { commitPartnerChange, hasCurrentPartnerAccount, loadPartnerSummary, partnerScopeKey, readPartnerChange } from "../src/lib/supabase/partner-workspace.ts";

const id = (end) => `9ab00000-0000-4000-8000-${end.toString().padStart(12,"0")}`;
const row = { workspace_id: id(1), brand_name: "Assigned Brand", relationship_kind: "assigned" };
const campaign = { campaign_id: id(2), workspace_id: id(1), brand_name: "Assigned Brand", campaign_title: "Campaign",
  campaign_kind: "ugc", campaign_state: "draft", visibility: "invite_only", created_at: "2026-11-25T17:00:00Z", published_at: null };
const result = (data) => ({ data, error: null });
function client(responses) {
  const calls = [];
  return { calls, rpc: async (...args) => { calls.push(args); assert.ok(responses.length); return responses.shift(); } };
}

test("summary validates assigned workspace membership and recognizes relationship updates", async () => {
  const correct = { brands: [row], campaigns: [campaign] };
  assert.deepEqual(await loadPartnerSummary(client([result(correct)])), correct);
  await assert.rejects(loadPartnerSummary(client([result({ ...correct, campaigns: [{ ...campaign, workspace_id: id(3) }] })])), /not confirmed/);
  assert.notEqual(partnerScopeKey([row]), partnerScopeKey([{ ...row, relationship_kind: "referred" }]));
  assert.equal(partnerScopeKey([{ ...row, workspace_id: id(6) }, row]), partnerScopeKey([row, { ...row, workspace_id: id(6) }]));
});

test("Partner sign-in uses the established identity RPC and tolerates absent older schema only", async () => {
  const probe = client([result(true), { data: null, error: { code: "PGRST202" } }, { data: null, error: { code: "42501" } }]);
  assert.equal(await hasCurrentPartnerAccount(probe), true);
  assert.equal(await hasCurrentPartnerAccount(probe), false);
  await assert.rejects(hasCurrentPartnerAccount(probe), (failure) => failure.code === "42501");
});

test("Partner management reconciles the original assignment after an unknown write", async () => {
  const command = { operation: "assignment", userId: id(3), requestId: id(4), workspaceId: id(1), active: true, relationship: "referred" };
  const receipt = { user_id: id(3), workspace_id: id(1), assignment_id: id(5), active: true, relationship_kind: "referred" };
  const failure = { data: null, error: { code: "", message: "Transport failure" } };
  const writes = client([failure, failure, result(receipt)]);
  const restored = readPartnerChange(JSON.stringify(command));
  assert.deepEqual(restored, command);
  await assert.rejects(commitPartnerChange(writes, restored, false));
  assert.equal(await commitPartnerChange(writes, restored, true), true);
  assert.deepEqual(writes.calls.map(([name]) => name), ["set_cosign_partner_brand_assignment", "get_my_partner_management_receipt", "get_my_partner_management_receipt"]);
  assert.equal(writes.calls[0][1].p_request_id, id(4));
  assert.equal(readPartnerChange(JSON.stringify({ ...command, workspaceId: "bad" })), null);
  await assert.rejects(commitPartnerChange(client([result({ ...receipt, workspace_id: id(6) })]), command, true), /not confirmed/);
});
