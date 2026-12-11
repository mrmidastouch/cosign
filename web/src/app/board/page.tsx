import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { ConnectedCreatorBoard } from "@/components/board/creator-board";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import {
  boardPreviewReady, creatorCommunityPreviewReady, creatorDealsPreviewReady,
  creatorDeskPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadAppearance } from "@/lib/supabase/appearance";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import { listPublicCampaignCards } from "@/lib/supabase/public-campaign-cards";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function BoardPage() {
  if (!boardPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) return redirectToSignIn();
  const [savedAppearance, resume, initialPage] = await Promise.all([
    loadAppearance(client).catch(() => null),
    loadCreatorOnboardingResume(client),
    listPublicCampaignCards(client, { limit: 20 }).catch(() => null),
  ]);
  const appearance = savedAppearance ?? "system";
  if (resume.kind !== "creator_ready" && resume.kind !== "creator_draft") notFound();
  return <ProductAnalyticsProvider userId={data.user.id} role="creator">
    <ConnectedCreatorBoard ownerUserId={data.user.id} appearance={appearance} deskReady={creatorDeskPreviewReady()}
      dealsReady={creatorDealsPreviewReady()}
      communityReady={creatorCommunityPreviewReady()}
      browseOnly={resume.kind === "creator_draft"} initialPage={initialPage}/>
  </ProductAnalyticsProvider>;
}
