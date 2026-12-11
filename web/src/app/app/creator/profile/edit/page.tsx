import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorProfileEditor, ProfileEditorLoadFailure } from "@/components/profile/profile-editor";
import { appearanceSettingsPreviewReady, creatorDeskPreviewReady, passwordRecoveryReady, supportTicketsPreviewReady } from "@/lib/onboarding-preview-gate";
import { createProfileMediaPreviewUrl } from "@/lib/supabase/profile-media";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadMyCreatorProfileForEdit } from "@/lib/supabase/profile-editor";
import { loadAppearance } from "@/lib/supabase/appearance";
import { getPublicAuthState } from "@/lib/supabase/request-scope";
import { profileEditorRetryPath } from "@/lib/profile-editor-route";
import { getOptionalSiteOrigin } from "@/lib/site-origin";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Edit creator profile · Cosign",
  robots: { index: false, follow: false },
};

export default async function CreatorProfileEditPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const auth = await getPublicAuthState(client);
  if (auth.status === "anonymous") await redirectToSignIn();
  if (auth.status !== "authenticated") {
    return <ProfileEditorLoadFailure role="creator" backHref="/app/creator/desk"
      retryHref={profileEditorRetryPath("creator")}/>;
  }
  const expectedUserId = auth.user.id;
  let recoverySiteOrigin: string | null = null;
  try { recoverySiteOrigin = getOptionalSiteOrigin(); } catch { /* Keep the recovery action unavailable for invalid origins. */ }
  const recoveryReady = passwordRecoveryReady() && recoverySiteOrigin !== null;
  const [appearanceResult, resume] = await Promise.all([
    withBoardReadTimeout(loadAppearance(client)).catch(() => null),
    withBoardReadTimeout(loadCreatorOnboardingResume(client)).catch(() => null),
  ]);
  const appearance = appearanceResult ?? "system";
  if (!resume) {
    return <ProfileEditorLoadFailure role="creator" backHref="/app/creator/desk"
      retryHref={profileEditorRetryPath("creator")} appearance={appearance}/>;
  }
  if (resume.kind !== "creator_ready") notFound();

  try {
    const profile = await withBoardReadTimeout(loadMyCreatorProfileForEdit(client, resume.profileId));
    const avatarUrl = profile.avatar_path
      ? await withBoardReadTimeout(createProfileMediaPreviewUrl(client, profile.avatar_path)).catch(() => null)
      : null;
    return <CreatorProfileEditor key={`${expectedUserId}:${profile.profile_id}`} expectedUserId={expectedUserId}
      initial={profile} initialAvatarUrl={avatarUrl} appearance={appearance}
      appearanceHref={appearanceSettingsPreviewReady()
        ? "/settings/appearance?role=creator&from=profile" : undefined}
      recoveryReady={recoveryReady} recoverySiteOrigin={recoverySiteOrigin}
      supportEnabled={supportTicketsPreviewReady()}/>;
  } catch {
    return <ProfileEditorLoadFailure role="creator" backHref="/app/creator/desk"
      retryHref={profileEditorRetryPath("creator")} appearance={appearance}/>;
  }
}
