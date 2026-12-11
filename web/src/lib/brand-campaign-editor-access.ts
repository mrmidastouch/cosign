import type { BrandCampaignSummary } from "./supabase/brand-campaign-summaries";
import type { CampaignSnapshot, CampaignType, SaveCampaignDraftInput } from "./supabase/campaigns";

export type BrandCampaignEditorMode = "owner" | "assigned";

export function brandCampaignEditorMode(
  workspaceOwner: boolean,
  kind: CampaignType,
  state: string,
  assignment?: BrandCampaignSummary | null,
): BrandCampaignEditorMode | null {
  if (!["draft", "published", "paused"].includes(state)) return null;
  if (workspaceOwner) return "owner";
  return assignment?.view_campaigns_visible === true && assignment.edit_campaigns_visible === true
    && assignment.campaign_type === kind
    && (kind !== "ugc" || assignment.edit_ugc_creator_requirements_visible === true) ? "assigned" : null;
}

export function delegatedEditorSnapshot(snapshot: CampaignSnapshot): CampaignSnapshot {
  const version = { ...snapshot.version, flat_pay_minor: null, currency_code: null,
    commission_terms: null, product_terms: null, reimbursement_terms: null };
  switch (snapshot.kind) {
    case "tiktok_shop": return { ...snapshot, version, productImages: [] };
    case "meta_ads": return { ...snapshot, version, details: snapshot.details && {
      ...snapshot.details, planned_ad_budget_minor: null, ad_budget_currency_code: null,
    } };
    case "ugc": return { ...snapshot, version };
  }
}

export function preserveDelegatedDraftFields(
  workspaceId: string, input: SaveCampaignDraftInput, base: CampaignSnapshot,
): SaveCampaignDraftInput | null {
  if (workspaceId !== base.campaign.brand_workspace_id || input.campaignId !== base.campaign.id ||
      input.expectedVersion !== base.version.version) return null;
  const content = { ...input.content, flatPayMinor: base.version.flat_pay_minor,
    currencyCode: base.version.currency_code, commissionTerms: base.version.commission_terms,
    productTerms: base.version.product_terms, reimbursementTerms: base.version.reimbursement_terms };
  if (input.kind === "meta_ads" && base.kind === "meta_ads") {
    return { ...input, content, plannedAdBudgetMinor: base.details?.planned_ad_budget_minor ?? null,
      adBudgetCurrencyCode: base.details?.ad_budget_currency_code ?? null };
  }
  if (input.kind === "tiktok_shop" && base.kind === "tiktok_shop") {
    return { ...input, content, productImagePaths: base.productImages.map((image) => image.storage_path) };
  }
  if (input.kind === "ugc" && base.kind === "ugc") {
    return { ...input, content };
  }
  return null;
}
