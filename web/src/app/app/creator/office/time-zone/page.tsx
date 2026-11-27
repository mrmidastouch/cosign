import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorTimeZoneSetting } from "@/components/desks/creator-time-zone-setting";
import { creatorDeskPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Time zone · Creator Office",
  robots: { index: false, follow: false },
};

export default async function CreatorTimeZonePage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const [{ data: auth, error: authError }, resume, appearance] = await Promise.all([
    getRequestAuthResponse(client),
    loadCreatorOnboardingResume(client).catch(() => null),
    loadAppearance(client).catch(() => null),
  ]);
  if (authError || !auth.user) return redirectToSignIn();
  if (!resume || resume.kind !== "creator_ready") notFound();
  return <CreatorTimeZoneSetting userId={auth.user.id} identityName={resume.displayName} appearance={appearance ?? "system"}/>;
}
