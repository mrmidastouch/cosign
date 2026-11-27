import { applicationsOpen, campaignIntakeLabel } from "./campaign-intake.ts";
import type { CampaignRecord } from "./supabase/campaigns";

export type BrandCampaignPublicationStateInput = {
  campaignState: string;
  visibility: string;
  published: boolean;
  publishedVersion: number | null;
  latestVersion: number;
  inviteOnlyReady?: boolean;
};

export type BrandCampaignPublicationState = {
  firstPublicDraft: boolean;
  pausedListing: boolean;
  canUpdateListing: boolean;
  canShowPublication: boolean;
  canStartPublication: boolean;
};

export function brandCampaignPublicationState({
  campaignState,
  visibility,
  published,
  publishedVersion,
  latestVersion,
  inviteOnlyReady = false,
}: BrandCampaignPublicationStateInput): BrandCampaignPublicationState {
  const supported = visibility === "public" || (inviteOnlyReady && visibility === "invite_only");
  const firstDraft = campaignState === "draft" && supported &&
    !published && publishedVersion === null;
  const pausedListing = campaignState === "paused" && supported &&
    publishedVersion !== null;
  const canUpdateListing = published && supported &&
    publishedVersion !== null && latestVersion > publishedVersion;
  const canShowPublication = firstDraft || pausedListing || canUpdateListing;

  return {
    firstPublicDraft: firstDraft && visibility === "public",
    pausedListing,
    canUpdateListing,
    canShowPublication,
    canStartPublication: !pausedListing && (firstDraft || canUpdateListing),
  };
}

export function recoveredCampaignPublicationMessage(
  confirmedVersion: number,
  campaign: Pick<CampaignRecord, "state" | "visibility" | "published_version"
    | "application_intake" | "applications_close_at">,
): string {
  const receipt = `Version ${confirmedVersion} was published.`;
  if (campaign.state === "paused") return `${receipt} This listing is now paused.`;
  if (campaign.state === "filled_or_closed") return `${receipt} This listing is now closed.`;
  if (campaign.state !== "published") return receipt;

  const live = `Version ${campaign.published_version} is live.`;
  const status = campaign.published_version === confirmedVersion ? live : `${receipt} ${live}`;
  if (campaign.visibility !== "public") return status;
  const intake = campaign.application_intake;
  const deadline = campaign.applications_close_at;
  const now = new Date();
  if (applicationsOpen(intake, deadline, now)) return `${status} Applications are open.`;
  return campaignIntakeLabel(intake, deadline, now) === "Applications paused"
    ? `${status} Applications are paused.`
    : `${status} Applications are closed.`;
}
