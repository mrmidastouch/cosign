import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorTrainingLocked } from "@/components/desks/creator-training-locked";
import {
  boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { loadAppearance } from "@/lib/supabase/appearance";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "Training · Cosign", robots: { index: false, follow: false } };

export default async function CreatorTrainingPage() {
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) await redirectToSignIn();
  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  return <CreatorTrainingLocked appearance={appearance} identityName={resume.displayName} ready={{
    Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
    Community: creatorCommunityPreviewReady(), Deals: creatorDealsPreviewReady(),
  }}/>;
}
