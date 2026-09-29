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

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Creator Office · Cosign",
  robots: { index: false, follow: false },
};

export default async function CreatorOfficePage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) await redirectToSignIn();

  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  try {
    const profile = await loadMyCreatorProfileForEdit(client, resume.profileId);
    const avatarUrl = profile.avatar_path
      ? await createProfileMediaPreviewUrl(client, profile.avatar_path).catch(() => null)
      : null;
    const progression = await loadMyCreatorProgression(client);
    return <CreatorOffice profile={{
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
    }}/>;
  } catch {
    return <CreatorOfficeLoadFailure appearance={appearance}/>;
  }
}
