import type { CreatorDealCard } from "../supabase/creator-deals";
import type { BrandCampaignSummary } from "../supabase/brand-campaign-summaries";

export function deskEntryDestination(
  role: "creator" | "brand",
  ready: { creator: boolean; brand: boolean },
): string | null {
  if (!ready[role]) return null;
  return role === "creator" ? "/app/creator/desk" : "/app/brand/desk";
}

export function deskRetryTarget(
  role: "creator" | "brand", workspaceId?: string,
): { action: string; workspaceId: string | null } {
  return role === "brand"
    ? { action: "/app/brand/desk", workspaceId: workspaceId || null }
    : { action: "/app/creator/desk", workspaceId: null };
}

export type CreatorDeskNextStep = {
  title: string;
  detail: string;
  href: string | null;
};

const dealPriority: Record<CreatorDealCard["deal_stage"], number> = {
  in_progress: 0,
  signed_pre_start: 1,
  accepted_or_outreach: 2,
  contract_pending: 3,
  brand_dispute: 4,
  creator_marked_complete: 5,
  payment_due: 6,
  payment_in_progress: 7,
  approved: 8,
  completed: 9,
  read_only_archive: 10,
};

export function creatorDeskNextStep(
  deals: CreatorDealCard[],
  options: { dealsReady: boolean; workspaceReady: boolean; boardReady: boolean },
): CreatorDeskNextStep {
  const deal = [...deals]
    .filter((item) => item.deal_stage !== "read_only_archive")
    .sort((a, b) => dealPriority[a.deal_stage] - dealPriority[b.deal_stage])
    .at(0);

  if (deal) {
    const campaign = deal.title?.trim() || "your campaign";
    const brand = deal.brand_display_name.trim() || "your brand";
    const detailHref = options.workspaceReady ? `/deals/${deal.deal_id}` : null;
    const dealsHref = options.dealsReady ? "/deals" : null;
    switch (deal.deal_stage) {
      case "in_progress":
        return {
          title: `Continue ${campaign}`,
          detail: `Your work with ${brand} is in progress.`,
          href: detailHref ?? dealsHref,
        };
      case "signed_pre_start":
        return {
          title: `Get ready for ${campaign}`,
          detail: `Your agreement with ${brand} is signed; the work has not started yet.`,
          href: detailHref ?? dealsHref,
        };
      case "accepted_or_outreach":
        return {
          title: `Keep ${campaign} in view`,
          detail: `The next step with ${brand} is contract setup.`,
          href: dealsHref,
        };
      case "contract_pending":
        return {
          title: `Your contract for ${campaign} is being prepared`,
          detail: `You’ll see it here when the contract flow is ready.`,
          href: dealsHref,
        };
      case "creator_marked_complete":
        return {
          title: `${campaign} is awaiting Brand review`,
          detail: `You marked the work complete. The Brand’s review is the next step.`,
          href: detailHref ?? dealsHref,
        };
      case "brand_dispute":
        return {
          title: `${campaign} is under review`,
          detail: `There is a completion review with ${brand}.`,
          href: detailHref ?? dealsHref,
        };
      case "approved":
        return {
          title: `${campaign} was approved`,
          detail: `Payment updates will appear when payment services are available.`,
          href: dealsHref,
        };
      case "payment_due":
      case "payment_in_progress":
        return {
          title: `Payment update for ${campaign}`,
          detail: `Open work to review the status recorded for this campaign.`,
          href: dealsHref,
        };
      case "completed":
        return {
          title: `Your work with ${brand} is complete`,
          detail: options.boardReady
            ? "Browse current campaigns when you’re ready for your next project."
            : "New work will appear here when it is available.",
          href: options.boardReady ? "/board" : null,
        };
      case "read_only_archive":
        break;
    }
  }

  return options.boardReady
    ? {
        title: "Find your next campaign",
        detail: "Explore published TikTok Shop, UGC, and Meta Ads opportunities.",
        href: "/board",
      }
    : {
        title: "Your next small win will appear here",
        detail: "Open work and eligible campaigns will show up when they’re available.",
        href: null,
      };
}

export type BrandDeskPriority = {
  campaign: BrandCampaignSummary;
  title: string;
  detail: string;
  destination: "applicants" | "campaigns";
};

export function brandDeskPriorities(
  campaigns: BrandCampaignSummary[],
): BrandDeskPriority[] {
  return campaigns
    .map((campaign): BrandDeskPriority | null => {
      if (campaign.pending_review_count > 0) {
        return {
          campaign,
          title: campaign.title || "Untitled campaign",
          detail: `${campaign.pending_review_count} application${campaign.pending_review_count === 1 ? "" : "s"} need review`,
          destination: "applicants",
        };
      }
      if (campaign.campaign_state === "draft" || campaign.campaign_state === "pending_checks") {
        return {
          campaign,
          title: campaign.latest_draft_title || campaign.title || "Untitled campaign",
          detail: campaign.campaign_state === "draft" ? "Campaign draft" : "Campaign checks pending",
          destination: "campaigns",
        };
      }
      return null;
    })
    .filter((priority): priority is BrandDeskPriority => priority !== null)
    .slice(0, 5);
}
