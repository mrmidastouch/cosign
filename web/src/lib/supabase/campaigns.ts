import type { SupabaseClient } from "@supabase/supabase-js";

export type CampaignType = "tiktok_shop" | "ugc" | "meta_ads";
export type CampaignVisibility = "public" | "invite_only";

export type CreateCampaignDraftInput = {
  workspaceId: string;
  kind: CampaignType;
  visibility: CampaignVisibility;
  requestId: string;
};

// Keep requestId stable across retries when the first response is lost. The
// server returns the original campaign ID and emits only one audit event.
export async function createCampaignDraft(
  client: SupabaseClient,
  input: CreateCampaignDraftInput,
): Promise<string> {
  const { data, error } = await client.rpc("create_campaign_draft", {
    p_workspace_id: input.workspaceId,
    p_kind: input.kind,
    p_visibility: input.visibility,
    p_request_id: input.requestId,
  });
  if (error) throw error;
  if (typeof data !== "string") {
    throw new Error("Campaign draft creation was not confirmed by the server.");
  }
  return data;
}

export type CampaignDraftExample = {
  url: string;
  note?: string | null;
};

export type CampaignDraftContent = {
  title?: string | null;
  brief?: string | null;
  requirements?: string | null;
  deliverablesSummary?: string | null;
  rightsSummary?: string | null;
  accountRequirements?: string | null;
  flatPayMinor?: number | null;
  currencyCode?: string | null;
  commissionTerms?: string | null;
  productTerms?: string | null;
  reimbursementTerms?: string | null;
  dueAt?: string | null;
  examples?: CampaignDraftExample[];
};

type CampaignDraftSaveBase = {
  campaignId: string;
  expectedVersion: number;
  requestId: string;
  content: CampaignDraftContent;
};

export type SaveCampaignDraftInput = CampaignDraftSaveBase & (
  | {
      kind: "tiktok_shop";
      productName?: string | null;
      shopProductUrl?: string | null;
      productVideoUrl?: string | null;
      productImagePaths?: string[];
    }
  | {
      kind: "ugc";
      postingModel?: string | null;
      requiredPlatform?: string | null;
      usageTerms?: string | null;
      revisionRounds?: number | null;
    }
  | {
      kind: "meta_ads";
      creativeScope?: string | null;
      plannedAdBudgetMinor?: number | null;
      adBudgetCurrencyCode?: string | null;
      usageTerms?: string | null;
    }
);

// Each call sends a complete draft snapshot. The caller keeps requestId and
// the same input for unknown-result retries; a changed edit gets a new key.
export async function saveCampaignDraft(
  client: SupabaseClient,
  input: SaveCampaignDraftInput,
): Promise<number> {
  const common = {
    p_campaign_id: input.campaignId,
    p_expected_version: input.expectedVersion,
    p_request_id: input.requestId,
    p_title: input.content.title,
    p_brief: input.content.brief,
    p_requirements: input.content.requirements,
    p_deliverables_summary: input.content.deliverablesSummary,
    p_rights_summary: input.content.rightsSummary,
    p_account_requirements: input.content.accountRequirements,
    p_flat_pay_minor: input.content.flatPayMinor,
    p_currency_code: input.content.currencyCode,
    p_commission_terms: input.content.commissionTerms,
    p_product_terms: input.content.productTerms,
    p_reimbursement_terms: input.content.reimbursementTerms,
    p_due_at: input.content.dueAt,
    p_example_urls: input.content.examples?.map((example) => example.url) ?? [],
    p_example_notes: input.content.examples?.map((example) => example.note ?? "") ?? [],
  };

  let result;
  switch (input.kind) {
    case "tiktok_shop":
      result = await client.rpc("save_shop_campaign_draft", {
        ...common,
        p_product_name: input.productName,
        p_shop_product_url: input.shopProductUrl,
        p_product_video_url: input.productVideoUrl,
        p_product_image_paths: input.productImagePaths ?? [],
      });
      break;
    case "ugc":
      result = await client.rpc("save_ugc_campaign_draft", {
        ...common,
        p_posting_model: input.postingModel,
        p_required_platform: input.requiredPlatform,
        p_usage_terms: input.usageTerms,
        p_revision_rounds: input.revisionRounds,
      });
      break;
    case "meta_ads":
      result = await client.rpc("save_meta_ads_campaign_draft", {
        ...common,
        p_creative_scope: input.creativeScope,
        p_planned_ad_budget_minor: input.plannedAdBudgetMinor,
        p_ad_budget_currency_code: input.adBudgetCurrencyCode,
        p_usage_terms: input.usageTerms,
      });
      break;
  }
  if (result.error) throw result.error;
  if (!Number.isInteger(result.data) || result.data < 2) {
    throw new Error("Campaign draft save was not confirmed by the server.");
  }
  return result.data;
}
