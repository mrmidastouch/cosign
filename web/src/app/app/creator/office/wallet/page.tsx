import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorWallet } from "@/components/desks/creator-wallet";
import {
  boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Wallet · Creator Office",
  robots: { index: false, follow: false },
};

export default async function CreatorWalletPage() {
  if (!creatorDeskPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await client.auth.getUser();
  if (authError || !auth.user) await redirectToSignIn();

  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  return <CreatorWallet appearance={appearance} ready={{
    desk: creatorDeskPreviewReady(),
    board: boardPreviewReady(),
    community: creatorCommunityPreviewReady(),
    deals: creatorDealsPreviewReady(),
  }}/>;
}
