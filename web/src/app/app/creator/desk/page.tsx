import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorDeskSetupView, CreatorDeskView, DeskEntryFailure } from "@/components/desks/desk-views";
import {
  boardPreviewReady, creatorDealWorkspacePreviewReady, creatorDealsPreviewReady,
  creatorCommunityPreviewReady, creatorDeskPreviewReady, creatorNotificationsPreviewReady,
  supportTicketsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { listCreatorDealPage } from "@/lib/supabase/creator-deals";
import { listPublicCampaignCards } from "@/lib/supabase/public-campaign-cards";
import { countMyUnreadNotifications } from "@/lib/supabase/in-app-notifications";
import { createProfileMediaPreviewUrl } from "@/lib/supabase/profile-media";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { getCreatorApplicationStatuses, listCreatorConnections } from "@/lib/supabase/applications";
import { applicationsOpen } from "@/lib/campaign-intake";
import { eligibleCreatorDeskCampaigns } from "@/lib/desks/desk-model";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorDeskPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  if (authError || !auth.user) return redirectToSignIn();
  const authenticatedUserId = auth.user.id;

  const [savedAppearance, resume] = await Promise.all([
    loadAppearance(client).catch(() => null),
    loadCreatorOnboardingResume(client).catch(() => null),
  ]);
  const appearance = savedAppearance ?? "system";
  if (!resume) return <DeskEntryFailure role="creator" appearance={appearance}/>;
  if (resume.kind === "creator_draft") {
    const connectionResult = await listCreatorConnections(client, authenticatedUserId).then((connections) =>
      connections.some((connection) => connection.creator_user_id !== authenticatedUserId)
        ? null
        : connections,
    ).catch(() => null);
    const verifiedAccountStatus = connectionResult === null
      ? "unavailable"
      : connectionResult.some((connection) => connection.ownership_verified_at !== null
        && ["connected", "sync_pending", "healthy", "permission_limited"].includes(connection.state))
        ? "verified"
        : "required";
    return <CreatorDeskSetupView appearance={appearance} name={resume.displayName}
      handle={resume.handle} currentScreen={resume.screen} verifiedAccountStatus={verifiedAccountStatus}
      browseCampaignsReady={boardPreviewReady()}/>;
  }
  if (resume.kind !== "creator_ready") notFound();

  const boardReady = boardPreviewReady();
  const [profileResult, dealResult, campaignRead, notificationResult] = await Promise.all([
    client.from("profiles").select("id,display_name,avatar_path")
      .eq("id", resume.profileId).maybeSingle(),
    listCreatorDealPage(client, { limit: 20 }).then((page) => page.deals).catch(() => null),
    boardReady
      ? listPublicCampaignCards(client, { limit: 20 }).then(async (page) => {
        const openCampaigns = page.cards.filter((campaign) =>
          applicationsOpen(campaign.application_intake, campaign.applications_close_at),
        );
        const applications = await getCreatorApplicationStatuses(client, openCampaigns.map((campaign) => ({
          campaign_id: campaign.campaign_id,
          published_version: campaign.published_version,
        })));
        return { openCampaigns, applications };
      }).catch(() => null)
      : Promise.resolve(null),
    creatorNotificationsPreviewReady()
      ? countMyUnreadNotifications(client, "creator").catch(() => null)
      : Promise.resolve(null),
  ]);
  if (!profileResult.error && (!profileResult.data || profileResult.data.id !== resume.profileId)) {
    // Keep the private route safe when the owned profile cannot be confirmed.
    notFound();
  }
  const dealReady = creatorDealsPreviewReady();
  const notificationsReady = creatorNotificationsPreviewReady();
  const avatarUrl = profileResult.data?.avatar_path
    ? await createProfileMediaPreviewUrl(client, profileResult.data.avatar_path).catch(() => null)
    : null;
  return <CreatorDeskView
    userId={authenticatedUserId}
    appearance={appearance}
    name={profileResult.data?.display_name || "Creator"}
    avatarUrl={avatarUrl}
    deals={dealResult ?? []}
    campaigns={campaignRead
      ? eligibleCreatorDeskCampaigns(campaignRead.openCampaigns, campaignRead.applications, dealResult ?? [])
      : []}
    unreadCount={notificationResult}
    dealLoadFailed={dealResult === null}
    campaignLoadFailed={boardReady && campaignRead === null}
    profileLoadFailed={!!profileResult.error}
    notificationLoadFailed={notificationsReady && notificationResult === null}
    ready={{
      board: boardReady,
      deals: dealReady,
      workspace: creatorDealWorkspacePreviewReady(),
      notifications: notificationsReady,
      community: creatorCommunityPreviewReady(),
      support: supportTicketsPreviewReady(),
    }}
  />;
}
