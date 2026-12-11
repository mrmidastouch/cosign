import assert from "node:assert/strict";
import test from "node:test";
import {
  emptyCampaignFinancialTerms, loadCampaignVersionFinancialTerms,
} from "../src/lib/supabase/campaign-financial-terms.ts";
import { saveCampaignDraft } from "../src/lib/supabase/campaigns.ts";

const campaign = "11111111-1111-4111-8111-111111111111";
const request = "22222222-2222-4222-8222-222222222222";
const authorizedTerms = { ...emptyCampaignFinancialTerms, flat_pay_minor: 12500, currency_code: "USD",
  planned_ad_budget_minor: 50000, ad_budget_currency_code: "USD" };

function scoped(result) {
  return { rpc: async (name, args) => {
    assert.equal(name, "get_campaign_version_financial_terms");
    assert.deepEqual(args, { p_campaign_id: campaign, p_campaign_version: 3 });
    return result;
  }, from: () => assert.fail("scoped reads must not reach raw financial fields") };
}

test("financial terms must belong to the exact requested campaign version", async () => {
  const row = { ...authorizedTerms, campaign_id: campaign, campaign_version: 3 };
  assert.deepEqual(await loadCampaignVersionFinancialTerms(scoped({ data: [row] }), campaign, 3), authorizedTerms);
  await assert.rejects(loadCampaignVersionFinancialTerms(scoped({ data: [{ ...row, campaign_version: 2 }] }),
    campaign, 3), /not confirmed/);
  assert.equal(await loadCampaignVersionFinancialTerms(scoped({ data: [] }), campaign, 3), null);
  await assert.rejects(loadCampaignVersionFinancialTerms(scoped({ error: { code: "42501" } }), campaign, 3),
    { code: "42501" });
});

test("only an unavailable function selects legacy financial columns", async () => {
  const reads = [];
  const client = scoped({ error: { code: "PGRST202" } });
  client.from = (table) => ({
    select: () => ({
      eq: (key, value) => {
        assert.deepEqual([key, value], ["campaign_id", campaign]);
        return { eq: (field, version) => {
          assert.deepEqual([field, version], ["version", 3]);
          reads.push(table);
          return { maybeSingle: async () => ({ data: table === "campaign_versions"
            ? { flat_pay_minor: 12500, currency_code: "USD" }
            : { planned_ad_budget_minor: 50000, ad_budget_currency_code: "USD" }, error: null }) };
        } };
      },
    }),
  });
  assert.deepEqual(await loadCampaignVersionFinancialTerms(client, campaign, 3, true), authorizedTerms);
  assert.deepEqual(reads, ["campaign_versions", "campaign_meta_ads_details"]);
});

test("assigned saves send editorial changes and use the same request key", async () => {
  const call = async (name, args) => {
    assert.equal(name, "save_assigned_campaign_draft");
    assert.equal(args.p_campaign_id, campaign);
    assert.equal(args.p_expected_version, 3);
    assert.equal(args.p_request_id, request);
    assert.equal(args.p_draft.p_title, "New brief");
    assert.equal(args.p_draft.p_creative_scope, "New creative scope");
    assert.equal(args.p_draft.p_flat_pay_minor, undefined);
    assert.equal(args.p_draft.p_planned_ad_budget_minor, undefined);
    return { data: 4, error: null };
  };
  const input = {
    campaignId: campaign, expectedVersion: 3, requestId: request, kind: "meta_ads",
    content: { title: "New brief", flatPayMinor: 1 },
    plannedAdBudgetMinor: 1, creativeScope: "New creative scope",
  };
  assert.equal(await saveCampaignDraft({ rpc: call }, input, "assigned"), 4);
});
