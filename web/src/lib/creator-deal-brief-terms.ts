import { formatMinorCurrency } from "./money-format.mjs";
import type { CreatorDealWorkspace } from "./supabase/creator-deal-workspace";

type BriefTerm = {
  label: string;
  value: string | null | undefined;
  href?: string;
};

function externalTerm(label: string, linkLabel: string, href: string | null): BriefTerm | null {
  if (!href) return null;
  try {
    const url = new URL(href);
    if (!["http:", "https:"].includes(url.protocol) || !url.hostname || url.username || url.password) return null;
    return { label, value: linkLabel, href: url.href };
  } catch {
    return null;
  }
}

export function creatorDealBriefTerms(workspace: CreatorDealWorkspace) {
  const groups: { label: string; terms: (BriefTerm | null)[] }[] = [{
    label: "Compensation",
    terms: [
      { label: "Flat fee", value: formatMinorCurrency(workspace.flat_pay_minor, workspace.currency_code) },
      { label: "Commission", value: workspace.commission_terms },
      { label: "Product", value: workspace.product_terms },
      { label: "Reimbursement", value: workspace.reimbursement_terms },
    ],
  }];

  const shop = workspace.shop_details;
  if (workspace.campaign_type === "tiktok_shop" && shop) {
    groups.push({ label: "TikTok Shop details", terms: [
      { label: "Product name", value: shop.product_name },
      externalTerm("Listing", "View on TikTok Shop", shop.shop_product_url),
      externalTerm("Product video", "Watch video", shop.product_video_url),
    ] });
  }
  const ads = workspace.meta_ads_details;
  if (workspace.campaign_type === "meta_ads" && ads) {
    groups.push({ label: "Meta Ads details", terms: [
      { label: "Creative scope", value: ads.creative_scope },
      { label: "Usage terms", value: ads.usage_terms },
      { label: "Planned ad budget", value: formatMinorCurrency(ads.planned_ad_budget_minor, ads.ad_budget_currency_code) },
    ] });
  }
  return groups.map((group) => ({
    ...group,
    terms: group.terms.filter((term): term is BriefTerm & { value: string } => Boolean(term?.value?.trim())),
  })).filter((group) => group.terms.length > 0);
}
