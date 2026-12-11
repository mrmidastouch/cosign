import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { CreatorDealWorkspaceView } from "@/components/deals/creator-deal-workspace";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { dealChatPreviewReady, creatorDealWorkspacePreviewReady, dealReviewsPreviewReady, dealCompletionDisputesPreviewReady,
  creatorRoomPreviewReady, creatorDeskPreviewReady, boardPreviewReady,
  creatorCommunityPreviewReady } from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadAppearance } from "@/lib/supabase/appearance";
import { validDealId } from "@/lib/supabase/deal-messages";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorDealWorkspacePage({
  params, searchParams,
}: { params: Promise<{ id: string }>; searchParams: Promise<{ dispute?: string | string[] }> }) {
  if (!creatorDealWorkspacePreviewReady()) notFound();
  const [{ id }, { dispute }] = await Promise.all([params, searchParams]);
  if (!validDealId(id)) notFound();
  if (dispute !== undefined && (typeof dispute !== "string" || !validDealId(dispute))) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const resume = await loadCreatorOnboardingResume(client);
  if (resume.kind !== "creator_ready") notFound();
  return <ProductAnalyticsProvider userId={data.user.id} role="creator">
    <CreatorDealWorkspaceView dealId={id.toLowerCase()} userId={data.user.id}
      identityName={resume.displayName}
      chatReady={dealChatPreviewReady()} roomReady={creatorRoomPreviewReady()}
      reviewsReady={dealReviewsPreviewReady()} disputesReady={dealCompletionDisputesPreviewReady()}
      disputeNotificationId={dispute?.toLowerCase()}
      deskReady={creatorDeskPreviewReady()} boardReady={boardPreviewReady()}
      communityReady={creatorCommunityPreviewReady()} appearance={appearance} />
  </ProductAnalyticsProvider>;
}
