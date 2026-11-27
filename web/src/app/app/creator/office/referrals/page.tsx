import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorReferralProgram } from "@/components/desks/creator-referral-program";
import { creatorDeskPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Referral program · Creator Office",
  robots: { index: false, follow: false },
};

export default async function CreatorReferralProgramPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  const authUser = auth.user;
  if (authError || !authUser) {
    await redirectToSignIn();
    notFound();
  }

  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const appearance = await loadAppearance(client).catch(() => null);

  return <CreatorReferralProgram
    appearance={appearance ?? "system"}
    identityName={resume.displayName}
    userId={authUser.id}
    role="creator"
  />;
}
