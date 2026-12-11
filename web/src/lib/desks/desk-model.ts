import type { CreatorDealCard } from "../supabase/creator-deals";
import type { CreatorCampaignApplicationStatus } from "../supabase/applications";
import type { PublicCampaignCard } from "../supabase/public-campaign-cards";
import type { BrandCampaignSummary } from "../supabase/brand-campaign-summaries";

/** Review work includes applications to superseded brief versions. */
export function brandDeskPendingReviews(campaign: Pick<BrandCampaignSummary, "pending_review_count" | "all_pending_review_count">): number {
  return campaign.all_pending_review_count ?? campaign.pending_review_count;
}

/** Keep a Creator's Desk focused on briefs they can still apply to. */
export function eligibleCreatorDeskCampaigns(
  campaigns: PublicCampaignCard[],
  applications: CreatorCampaignApplicationStatus[],
  deals: CreatorDealCard[] = [],
): PublicCampaignCard[] {
  const appliedVersions = new Set(applications.map((application) =>
    `${application.campaign_id}:${application.campaign_version}`,
  ));
  for (const deal of deals) {
    // Declined outreach and completed work are terminal. The outreach
    // transition intentionally releases those campaigns for later applications.
    if (deal.deal_stage === "completed" || deal.deal_stage === "read_only_archive") continue;
    appliedVersions.add(`${deal.campaign_id}:${deal.campaign_version}`);
  }
  return campaigns.filter((campaign) =>
    !appliedVersions.has(`${campaign.campaign_id}:${campaign.published_version}`),
  );
}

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
  stateLabel: string;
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
          stateLabel: "Your next action",
          title: `Continue ${campaign}`,
          detail: `Your work with ${brand} is in progress.`,
          href: detailHref ?? dealsHref,
        };
      case "signed_pre_start":
        return {
          stateLabel: "Agreement signed",
          title: `Get ready for ${campaign}`,
          detail: `Your agreement with ${brand} is signed; the work has not started yet.`,
          href: detailHref ?? dealsHref,
        };
      case "accepted_or_outreach":
        return {
          stateLabel: "Waiting on Brand",
          title: `Contract setup for ${campaign}`,
          detail: `The next step with ${brand} is contract setup.`,
          href: dealsHref,
        };
      case "contract_pending":
        return {
          stateLabel: "Waiting on Brand",
          title: `Agreement for ${campaign} not sent yet`,
          detail: `${brand} has not sent the terms. You don’t need to do anything yet.`,
          href: dealsHref,
        };
      case "creator_marked_complete":
        return {
          stateLabel: "Waiting on Brand",
          title: `${campaign} is awaiting Brand review`,
          detail: `You marked the work complete. The Brand’s review is next.`,
          href: detailHref ?? dealsHref,
        };
      case "brand_dispute":
        return {
          stateLabel: "Under review",
          title: `${campaign} is under review`,
          detail: `There is a completion review with ${brand}.`,
          href: detailHref ?? dealsHref,
        };
      case "approved":
        return {
          stateLabel: "Approved",
          title: `${campaign} was approved`,
          detail: `Payment updates will appear when payment services are available.`,
          href: dealsHref,
        };
      case "payment_due":
      case "payment_in_progress":
        return {
          stateLabel: "Payment status",
          title: `Payment update for ${campaign}`,
          detail: `Open work to review the status recorded for this campaign.`,
          href: dealsHref,
        };
      case "completed":
        return {
          stateLabel: "Complete",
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
        stateLabel: "Your next action",
        title: "Find your next campaign",
        detail: "Explore published TikTok Shop, UGC, and Meta Ads opportunities.",
        href: "/board",
      }
    : {
        stateLabel: "No active work",
        title: "No open work",
        detail: "Accepted work and eligible campaigns show here.",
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
