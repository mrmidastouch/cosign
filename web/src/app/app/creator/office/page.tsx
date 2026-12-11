import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorOffice, CreatorOfficeLoadFailure } from "@/components/desks/creator-office";
import {
  appearanceSettingsPreviewReady, boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady, creatorRankPathPreviewReady, supportTicketsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { createProfileMediaPreviewUrl } from "@/lib/supabase/profile-media";
import { loadMyCreatorProfileForEdit } from "@/lib/supabase/profile-editor";
import { loadMyCreatorProgression } from "@/lib/creator-progression";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Creator Office · Cosign",
  robots: { index: false, follow: false },
};

export default async function CreatorOfficePage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  if (authError || !auth.user) return redirectToSignIn();

  const appearancePromise = loadAppearance(client).catch(() => null);
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume) {
    return <CreatorOfficeLoadFailure appearance={await appearancePromise ?? "system"}/>;
  }
  if (resume.kind !== "creator_ready") notFound();
  const appearance = await appearancePromise ?? "system";
  try {
    const profile = await loadMyCreatorProfileForEdit(client, resume.profileId);
    const avatarUrl = profile.avatar_path
      ? await createProfileMediaPreviewUrl(client, profile.avatar_path).catch(() => null)
      : null;
    const progression = await loadMyCreatorProgression(client);
    return <CreatorOffice userId={auth.user.id} profile={{
      displayName: profile.display_name,
      handle: profile.handle,
      avatarUrl,
    }} progression={progression} appearance={appearance} ready={{
      desk: creatorDeskPreviewReady(),
      board: boardPreviewReady(),
      community: creatorCommunityPreviewReady(),
      deals: creatorDealsPreviewReady(),
      support: supportTicketsPreviewReady(),
      appearance: appearanceSettingsPreviewReady(),
      rankPath: creatorRankPathPreviewReady(),
      dailyQuests: process.env.COSIGN_DAILY_QUESTS_ENABLED === "true",
    }}/>;
  } catch {
    return <CreatorOfficeLoadFailure appearance={appearance}/>;
  }
}
