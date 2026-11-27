import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { CreatorWallet } from "@/components/desks/creator-wallet";
import {
  boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady, creatorWalletWithdrawalPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Wallet · Creator Office",
  robots: { index: false, follow: false },
};

export default async function CreatorWalletPage({ searchParams }: {
  searchParams: Promise<{ notice?: string | string[] }>;
}) {
  if (!creatorDeskPreviewReady()) notFound();
  const { notice } = await searchParams;
  if (notice !== undefined && (typeof notice !== "string"
      || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(notice))) notFound();
  const client = await createServerSupabaseClient();
  const { data: auth, error: authError } = await getRequestAuthResponse(client);
  if (authError || !auth.user) return redirectToSignIn();
  const authenticatedUser = auth.user;

  const resume = await loadCreatorOnboardingResume(client).catch(() => null);
  if (!resume || resume.kind !== "creator_ready") notFound();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  return <CreatorWallet ownerId={authenticatedUser.id} identityName={resume.displayName}
    noticeId={notice?.toLowerCase()} appearance={appearance} withdrawalPreview={creatorWalletWithdrawalPreviewReady()} ready={{
    desk: creatorDeskPreviewReady(),
    board: boardPreviewReady(),
    community: creatorCommunityPreviewReady(),
    deals: creatorDealsPreviewReady(),
  }}/>;
}
