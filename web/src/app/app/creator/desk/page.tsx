import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorDeskView, DeskEntryFailure } from "@/components/desks/desk-views";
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
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorDeskPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) await redirectToSignIn();

  const [savedAppearance, resume] = await Promise.all([
    loadAppearance(client).catch(() => null),
    loadCreatorOnboardingResume(client).catch(() => null),
  ]);
  const appearance = savedAppearance ?? "system";
  if (!resume) return <DeskEntryFailure role="creator" appearance={appearance}/>;
  if (resume.kind !== "creator_ready") notFound();

  const [profileResult, dealResult, campaignResult, notificationResult] = await Promise.all([
    client.from("profiles").select("id,display_name,avatar_path")
      .eq("id", resume.profileId).maybeSingle(),
    listCreatorDealPage(client, { limit: 20 }).then((page) => page.deals).catch(() => null),
    listPublicCampaignCards(client, { limit: 20 }).then((page) => page.cards).catch(() => null),
    creatorNotificationsPreviewReady()
      ? countMyUnreadNotifications(client, "creator").catch(() => null)
      : Promise.resolve(null),
  ]);
  if (!profileResult.error && (!profileResult.data || profileResult.data.id !== resume.profileId)) {
    // Keep the private route safe when the owned profile cannot be confirmed.
    notFound();
  }
  const dealReady = creatorDealsPreviewReady();
  const boardReady = boardPreviewReady();
  const notificationsReady = creatorNotificationsPreviewReady();
  const avatarUrl = profileResult.data?.avatar_path
    ? await createProfileMediaPreviewUrl(client, profileResult.data.avatar_path).catch(() => null)
    : null;
  return <CreatorDeskView
    appearance={appearance}
    name={profileResult.data?.display_name || "Creator"}
    avatarUrl={avatarUrl}
    deals={dealResult ?? []}
    campaigns={campaignResult ?? []}
    unreadCount={notificationResult}
    dealLoadFailed={dealResult === null}
    campaignLoadFailed={campaignResult === null}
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
