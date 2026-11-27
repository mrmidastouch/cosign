import assert from "node:assert/strict";
import test from "node:test";
import {
  getStaffCampaignDealInvestigation,
  StaffCampaignDealInvestigationError,
} from "../src/lib/supabase/staff-campaign-deal-investigation.ts";

const id = "62000000-0000-0000-0000-000000000001";
const timestamp = "2026-11-06T12:00:00.000Z";

function deal(overrides = {}) {
  return {
    entity_type: "deal",
    entity_id: id,
    found: true,
    campaign_id: "62000000-0000-0000-0000-000000000002",
    campaign_type: "ugc",
    stage: "payment_due",
    accepted_at: timestamp,
    created_at: timestamp,
    updated_at: timestamp,
    contract_version: 1,
    contract_state: "signed",
    deliverables: {
      total: 2,
      not_started: 0,
      submitted: 0,
      replaced_pre_review: 0,
      in_review: 0,
      revision_requested: 0,
      resubmitted: 0,
      approved: 2,
    },
    payment: {
      total: 2,
      funding_status_counts: { not_received: 2, received: 0, cleared: 0, returned: 0 },
      submission_status_counts: { not_reported: 2, brand_reported_sent: 0, brand_reported_cancelled: 0 },
    },
    ...overrides,
  };
}

function client(data) {
  const calls = [];
  return {
    calls,
    rpc: async (name, args) => {
      calls.push({ name, args });
      return { data, error: null };
    },
  };
}

test("deal investigation accepts and preserves aggregate status for multiple payment cycles", async () => {
  const payload = deal({
    payment: {
      total: 3,
      funding_status_counts: { not_received: 1, received: 1, cleared: 1, returned: 0 },
      submission_status_counts: { not_reported: 1, brand_reported_sent: 1, brand_reported_cancelled: 1 },
    },
  });
  const supabase = client(payload);

  const result = await getStaffCampaignDealInvestigation(supabase, {
    entityType: "deal",
    entityId: id,
  });

  assert.deepEqual(result.payment, payload.payment);
  assert.deepEqual(supabase.calls, [{
    name: "get_staff_campaign_deal_investigation",
    args: { p_entity_type: "deal", p_entity_id: id },
  }]);
});

test("deal investigation rejects inconsistent, empty, or private payment summaries", async () => {
  const malformed = [
    deal({ payment: { ...deal().payment, total: 0 } }),
    deal({ payment: { ...deal().payment, funding_status_counts: { not_received: 1, received: 0, cleared: 0, returned: 0 } } }),
    deal({ payment: { ...deal().payment, provider_payment_id: "private" } }),
    deal({ payment: { ...deal().payment, submission_status_counts: { not_reported: 2, brand_reported_sent: 0 } } }),
  ];

  for (const payload of malformed) {
    await assert.rejects(
      getStaffCampaignDealInvestigation(client(payload), { entityType: "deal", entityId: id }),
      (error) => error instanceof StaffCampaignDealInvestigationError && error.operation === "retryable",
    );
  }
});

test("deal investigation represents no payment obligations as null", async () => {
  const result = await getStaffCampaignDealInvestigation(client(deal({ payment: null })), {
    entityType: "deal",
    entityId: id,
  });
  assert.equal(result.payment, null);
});
