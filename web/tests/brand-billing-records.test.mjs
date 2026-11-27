import assert from "node:assert/strict";
import test from "node:test";
import { listBrandBillingDeals } from "../src/lib/supabase/brand-billing.ts";

const workspaceId = "11111111-1111-4111-8111-111111111111";
const acceptedAt = "2026-11-25T16:00:00.123456Z";
const activityAt = "2026-11-25T18:00:00.234567Z";
const billingRpc = "list_brand_billing_deals";
const inboxRpc = "list_brand_private_inbox";
const dealId = (index) => `22222222-2222-4222-8222-${String(index).padStart(12, "0")}`;
const billingRows = Array.from({ length: 21 }, (_, index) => ({
  deal_id: dealId(21 - index),
  campaign_title: "Campaign",
  creator_display_name: "QA Creator",
  creator_handle: "qa_creator",
  accepted_at: acceptedAt,
}));
const inboxRows = billingRows.map((row) => ({
  ...row,
  campaign_id: "33333333-3333-4333-8333-333333333333",
  campaign_version: 1,
  campaign_type: "ugc",
  creator_profile_id: "44444444-4444-4444-8444-444444444444",
  deal_stage: "contract_pending",
  deal_origin: "campaign_application",
  activity_at: activityAt,
  last_message_at: activityAt,
  last_message_preview: "Private conversation",
  last_message_sender_role: "brand",
}));

test("Billing uses an exact acceptance cursor and returns only deal labels", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: args.p_before_at ? billingRows.slice(-1) : billingRows, error: null };
  } };
  const page = await listBrandBillingDeals(client, workspaceId, null);
  assert.equal(page.items.length, 20);
  assert.deepEqual(page.items[0], {
    deal_id: dealId(21), campaign_title: "Campaign",
    creator_display_name: "QA Creator", creator_handle: "qa_creator",
  });
  assert.deepEqual(page.nextCursor, { source: "billing", timestamp: acceptedAt, dealId: dealId(2) });
  const second = await listBrandBillingDeals(client, workspaceId, page.nextCursor);
  assert.deepEqual(second.items.map((row) => row.deal_id), [dealId(1)]);
  assert.equal(second.nextCursor, null);
  assert.deepEqual(calls, [
    { name: billingRpc, args: {
      p_workspace_id: workspaceId, p_before_at: null, p_before_id: null, p_limit: 21,
    } },
    { name: billingRpc, args: {
      p_workspace_id: workspaceId, p_before_at: acceptedAt, p_before_id: dealId(2), p_limit: 21,
    } },
  ]);
});

test("An older backend keeps its existing Inbox cursor until the next head read", async () => {
  const calls = [];
  let migrated = false;
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    if (name === billingRpc) {
      return migrated ? { data: billingRows, error: null } : { error: { code: "PGRST202" } };
    }
    return { data: args.p_before_at ? inboxRows.slice(-1) : inboxRows, error: null };
  } };
  const legacy = await listBrandBillingDeals(client, workspaceId, null);
  assert.equal(legacy.items.length, 20);
  assert.ok(legacy.items.every((row) => !Object.hasOwn(row, "last_message_preview")));
  assert.deepEqual(legacy.nextCursor, { source: "inbox", timestamp: activityAt, dealId: dealId(2) });
  migrated = true;
  assert.equal((await listBrandBillingDeals(client, workspaceId, legacy.nextCursor)).items.length, 1);
  assert.deepEqual(calls.map(({ name }) => name), [billingRpc, inboxRpc, inboxRpc]);
  assert.equal(calls[2].args.p_before_at, activityAt);
  assert.equal((await listBrandBillingDeals(client, workspaceId, null)).nextCursor.source, "billing");
});

test("Billing does not switch readers on access denial or on a failed acceptance cursor", async () => {
  for (const [code, before] of [
    ["42501", null],
    ["PGRST202", { source: "billing", timestamp: acceptedAt, dealId: dealId(2) }],
  ]) {
    const calls = [];
    const client = { rpc: async (name) => {
      calls.push(name);
      return { error: { code } };
    } };
    await assert.rejects(listBrandBillingDeals(client, workspaceId, before), { code });
    assert.deepEqual(calls, [billingRpc]);
  }
  await assert.rejects(listBrandBillingDeals({
    rpc: async () => ({ data: [null], error: null }),
  }, workspaceId, null), /not confirmed/);
});
