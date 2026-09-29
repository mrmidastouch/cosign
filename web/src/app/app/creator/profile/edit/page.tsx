import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorProfileEditor, ProfileEditorLoadFailure } from "@/components/profile/profile-editor";
import { appearanceSettingsPreviewReady, creatorDeskPreviewReady, passwordRecoveryPreviewReady, supportTicketsPreviewReady } from "@/lib/onboarding-preview-gate";
import { createProfileMediaPreviewUrl } from "@/lib/supabase/profile-media";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadMyCreatorProfileForEdit } from "@/lib/supabase/profile-editor";
import { loadAppearance } from "@/lib/supabase/appearance";
import { profileEditorRetryPath } from "@/lib/profile-editor-route";
import { getOptionalSiteOrigin } from "@/lib/site-origin";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorProfileEditPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) await redirectToSignIn();
  let recoverySiteOrigin: string | null = null;
  try { recoverySiteOrigin = getOptionalSiteOrigin(); } catch { /* Keep the recovery action unavailable for invalid origins. */ }
  const recoveryReady = passwordRecoveryPreviewReady() && recoverySiteOrigin !== null;
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume) {
    return <ProfileEditorLoadFailure role="creator" backHref="/app/creator/desk"
      retryHref={profileEditorRetryPath("creator")} appearance={appearance}/>;
  }
  if (resume.kind !== "creator_ready") notFound();

  try {
    const profile = await loadMyCreatorProfileForEdit(client, resume.profileId);
    const avatarUrl = profile.avatar_path
      ? await createProfileMediaPreviewUrl(client, profile.avatar_path).catch(() => null)
      : null;
    return <CreatorProfileEditor initial={profile} initialAvatarUrl={avatarUrl} appearance={appearance}
      appearanceHref={appearanceSettingsPreviewReady()
        ? "/settings/appearance?role=creator&from=profile" : undefined}
      recoveryReady={recoveryReady} recoverySiteOrigin={recoverySiteOrigin}
      supportEnabled={supportTicketsPreviewReady()}/>;
  } catch {
    return <ProfileEditorLoadFailure role="creator" backHref="/app/creator/desk"
      retryHref={profileEditorRetryPath("creator")} appearance={appearance}/>;
  }
}
