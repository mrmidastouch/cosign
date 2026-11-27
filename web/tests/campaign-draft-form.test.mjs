import assert from "node:assert/strict";
import test from "node:test";
import { formFromSnapshot, saveInputFromForm } from "../src/lib/campaign-draft-form.ts";
import { saveCampaignDraft } from "../src/lib/supabase/campaigns.ts";

const common = {
  campaign: { id: "campaign-id" },
  version: {
    version: 4, title: "Summer launch", brief: "Creator brief",
    requirements: null, deliverables_summary: "Two videos", rights_summary: null,
    deliverable_items: [{ id: "10000000-0000-4000-8000-000000000001",
      title: "Tutorial", instructions: "Show the product in use." }],
    account_requirements: null, flat_pay_minor: 12550, currency_code: "USD",
    commission_terms: null, product_terms: null, reimbursement_terms: null, due_at: null,
  },
  examples: [{ position: 1, reference_url: "https://example.com/a", note: "Opening hook" }],
};

test("Shop draft round trip keeps existing media and three example slots", () => {
  const form = formFromSnapshot({ ...common, kind: "tiktok_shop",
    details: { product_name: "Serum", shop_product_url: "https://shop.example/serum",
      product_video_url: null },
    productImages: [
      { position: 1, storage_path: "campaign-shop-media/campaign-id/one.jpg" },
      { position: 2, storage_path: "campaign-shop-media/campaign-id/two.jpg" },
    ],
  });
  const input = saveInputFromForm("campaign-id", 4, "request-id", form);
  assert.equal(input.kind, "tiktok_shop");
  assert.equal(input.content.flatPayMinor, 12550);
  assert.equal(input.content.examples.length, 3);
  assert.equal(input.content.examples[0].url, "https://example.com/a");
  assert.deepEqual(input.content.deliverableItems, [{
    id: "10000000-0000-4000-8000-000000000001", title: "Tutorial",
    instructions: "Show the product in use.",
  }]);
  assert.deepEqual(input.productImagePaths, [
    "campaign-shop-media/campaign-id/one.jpg", "campaign-shop-media/campaign-id/two.jpg",
  ]);
  assert.equal(input.productName, "Serum");
  assert.deepEqual(input.content.requiredTwoAccountPlatforms, []);
});

test("UGC and Meta fields remain category-specific", () => {
  const ugc = formFromSnapshot({ ...common, kind: "ugc",
    details: { posting_model: "creator_posts", required_platform: "TikTok",
      usage_terms: "90 days", revision_rounds: 2 } });
  const ugcInput = saveInputFromForm("campaign-id", 4, "request-id", ugc);
  assert.equal(ugcInput.kind, "ugc");
  assert.equal(ugcInput.revisionRounds, 2);
  assert.equal("productImagePaths" in ugcInput, false);
  ugc.requiredTwoAccountPlatforms = ["tiktok"];
  assert.deepEqual(saveInputFromForm("campaign-id", 4, "request-id", ugc)
    .content.requiredTwoAccountPlatforms, ["tiktok"]);
  ugc.requiredTwoAccountPlatforms = ["instagram"];
  assert.throws(() => saveInputFromForm("campaign-id", 4, "request-id", ugc), /match the UGC/);

  const meta = formFromSnapshot({ ...common, kind: "meta_ads",
    version: { ...common.version, requirements: "Introduce the new hydration line." },
    details: { creative_scope: "Three concepts", planned_ad_budget_minor: 99999,
      ad_budget_currency_code: "USD", usage_terms: "Six months" } });
  const metaInput = saveInputFromForm("campaign-id", 4, "request-id", meta);
  assert.equal(metaInput.kind, "meta_ads");
  assert.equal(metaInput.plannedAdBudgetMinor, 99999);
  assert.equal(meta.requirements, "Introduce the new hydration line.");
  assert.equal(metaInput.content.requirements, "Introduce the new hydration line.");
  assert.equal("revisionRounds" in metaInput, false);
});

test("invalid money and unsafe reference links fail before a save is sent", () => {
  const form = formFromSnapshot({ ...common, kind: "ugc", details: null });
  form.flatPay = "12.345";
  assert.throws(() => saveInputFromForm("campaign-id", 4, "request-id", form), /Flat payout/);
  form.flatPay = "12.34";
  form.examples[0].url = "javascript:alert(1)";
  assert.throws(() => saveInputFromForm("campaign-id", 4, "request-id", form), /Video example 1/);
});

test("checklist titles and instructions are validated and trimmed without parsing the overview", () => {
  const form = formFromSnapshot({ ...common, kind: "ugc", details: null });
  form.deliverableItems[0].title = "  Tutorial  ";
  form.deliverableItems[0].instructions = "  Show the product.  ";
  form.deliverablesSummary = "Two videos";
  const input = saveInputFromForm("campaign-id", 4, "request-id", form);
  assert.deepEqual(input.content.deliverableItems[0], {
    id: "10000000-0000-4000-8000-000000000001",
    title: "Tutorial", instructions: "Show the product.",
  });
  assert.equal(input.content.deliverablesSummary, "Two videos");

  form.deliverableItems[0].title = " ";
  assert.throws(() => saveInputFromForm("campaign-id", 4, "request-id", form), /needs a title/);
});

test("campaign save uses the checklist RPC with the full structured payload", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: 5, error: null };
  } };
  const input = {
    campaignId: "11111111-1111-4111-8111-111111111111",
    expectedVersion: 4,
    requestId: "22222222-2222-4222-8222-222222222222",
    kind: "ugc",
    content: {
      deliverablesSummary: "One video, due with the campaign.",
      deliverableItems: [{ id: "33333333-3333-4333-8333-333333333333",
        title: "Final video", instructions: "Post the approved edit." }],
      requiredTwoAccountPlatforms: ["instagram"],
    },
    postingModel: "creator_posts",
    creatorAccountSetup: "existing_account",
    followerMinimum: 1200,
    accountAgeMinimum: "6_months",
  };
  assert.equal(await saveCampaignDraft(client, input), 5);
  assert.equal(calls[0].name, "save_ugc_campaign_draft_with_creator_requirements");
  assert.deepEqual(calls[0].args.p_deliverable_items, input.content.deliverableItems);
  assert.deepEqual(calls[0].args.p_required_two_account_platforms, ["instagram"]);
  assert.equal(calls[0].args.p_deliverables_summary, input.content.deliverablesSummary);
  assert.equal(calls[0].args.p_creator_account_setup, "existing_account");
  assert.equal(calls[0].args.p_follower_minimum, 1200);
  assert.equal(calls[0].args.p_account_age_minimum, "6_months");
});

test("amounts use the currency's minor-unit precision", () => {
  const yen = formFromSnapshot({ ...common, kind: "ugc", details: null,
    version: { ...common.version, flat_pay_minor: 1200, currency_code: "JPY" } });
  assert.equal(yen.flatPay, "1200");
  assert.equal(saveInputFromForm("campaign-id", 4, "request-id", yen).content.flatPayMinor, 1200);
  yen.flatPay = "12.50";
  assert.throws(() => saveInputFromForm("campaign-id", 4, "request-id", yen), /0 decimal places/);

  const dinar = formFromSnapshot({ ...common, kind: "ugc", details: null,
    version: { ...common.version, flat_pay_minor: 12550, currency_code: "KWD" } });
  assert.equal(dinar.flatPay, "12.550");
  assert.equal(saveInputFromForm("campaign-id", 4, "request-id", dinar).content.flatPayMinor, 12550);
});
