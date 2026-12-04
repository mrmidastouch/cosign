import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorFriendSharedAnalytics, type FriendSharedAnalyticsState } from "@/components/community/creator-friend-shared-analytics";
import { CreatorFriendProfileOwnerGate } from "@/components/community/creator-community";
import {
  boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { getPublicAuthState } from "@/lib/supabase/request-scope";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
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
  const { profileId } = await params;
  if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(profileId)) notFound();
  const ready = { desk: creatorDeskPreviewReady(), board: boardPreviewReady(), deals: creatorDealsPreviewReady() };
  const failure = (appearance: "light" | "dark" | "system" = "system") =>
    <CreatorFriendSharedAnalytics profileId={profileId} creatorName={null}
      state="load_error" appearance={appearance} ready={ready}/>;
  const auth = await getPublicAuthState(client);
  if (auth.status === "anonymous") return redirectToSignIn();
  if (auth.status !== "authenticated") return failure();
  const [resume, savedAppearance] = await Promise.all([
    withBoardReadTimeout(loadCreatorOnboardingResume(client)).catch(() => null),
    withBoardReadTimeout(loadAppearance(client)).catch(() => null),
  ]);
  const appearance = savedAppearance ?? "system";
  if (!resume) return failure(appearance);
  if (resume.kind !== "creator_ready") notFound();
  let profile;
  try {
    profile = await withBoardReadTimeout(getCreatorFriendProfile(client, profileId));
  } catch {
    return failure(appearance);
  }
  if (!profile) notFound();

  let state: FriendSharedAnalyticsState = "not_friends";
  let creatorName: string | null = null;
  if (profile.friendship_state === "friends") {
    creatorName = profile.display_name;
    const sharing = await withBoardReadTimeout(getCreatorFriendAnalyticsSharing(client, profileId)).catch(() => null);
    state = sharing === null ? "sharing_error"
      : sharing.shared_with_me ? "consented_unavailable" : "not_shared";
  }
  return <CreatorFriendProfileOwnerGate userId={auth.user.id}><CreatorFriendSharedAnalytics
    profileId={profile.profile_id}
    creatorName={creatorName}
    state={state}
    appearance={appearance}
    ready={ready}
  /></CreatorFriendProfileOwnerGate>;
}
