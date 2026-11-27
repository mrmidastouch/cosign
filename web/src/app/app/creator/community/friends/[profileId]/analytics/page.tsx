import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorFriendSharedAnalytics, type FriendSharedAnalyticsState } from "@/components/community/creator-friend-shared-analytics";
import {
  boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import {
  getCreatorFriendAnalyticsSharing, getCreatorFriendProfile,
} from "@/lib/supabase/creator-friends";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Shared analytics · Creator Community",
  robots: { index: false, follow: false },
};

export default async function CreatorFriendSharedAnalyticsPage({
  params,
}: {
  params: Promise<{ profileId: string }>;
}) {
  if (!creatorCommunityPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  if (authError || !auth.user) await redirectToSignIn();
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();

  const { profileId } = await params;
  const profile = await getCreatorFriendProfile(client, profileId).catch(() => null);
  if (!profile) notFound();

  let state: FriendSharedAnalyticsState = "not_friends";
  let creatorName: string | null = null;
  if (profile.friendship_state === "friends") {
    creatorName = profile.display_name;
    const sharing = await getCreatorFriendAnalyticsSharing(client, profileId).catch(() => null);
    state = sharing === null ? "sharing_error"
      : sharing.shared_with_me ? "consented_unavailable" : "not_shared";
  }
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";

  return <CreatorFriendSharedAnalytics
    profileId={profile.profile_id}
    creatorName={creatorName}
    state={state}
    appearance={appearance}
    ready={{ desk: creatorDeskPreviewReady(), board: boardPreviewReady(), deals: creatorDealsPreviewReady() }}
  />;
}
