import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorRankPath } from "@/components/desks/creator-rank-path";
import { loadMyCreatorRankPath } from "@/lib/creator-rank-path";
import { creatorRankPathPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Cosign ranks · Creator Office",
  robots: { index: false, follow: false },
};

export default async function CreatorRankPathPage() {
  if (!creatorRankPathPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  const user = auth.user;
  if (authError || !user) return redirectToSignIn();

  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const [appearance, snapshot] = await Promise.all([
    loadAppearance(client).catch(() => null),
    loadMyCreatorRankPath(client),
  ]);
  return <CreatorRankPath userId={user.id} snapshot={snapshot} appearance={appearance ?? "system"}/>;
}
