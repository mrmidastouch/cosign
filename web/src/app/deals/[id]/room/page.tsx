import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { CampaignRoomView } from "@/components/campaign-room";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { contentReportsPreviewReady, creatorRoomPreviewReady, creatorDeskPreviewReady, boardPreviewReady,
  creatorCommunityPreviewReady } from "@/lib/onboarding-preview-gate";
import {
  loadCampaignRoomContext, loadCreatorRoomDeal,
} from "@/lib/supabase/campaign-room";
import { validDealId } from "@/lib/supabase/deal-messages";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { getCreatorDealWorkspace } from "@/lib/supabase/creator-deal-workspace";
import styles from "./creator-room.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function CreatorCampaignRoomPage({
  params,
}: { params: Promise<{ id: string }> }) {
  if (!creatorRoomPreviewReady()) notFound();
  const { id } = await params;
  if (!validDealId(id)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const resume = await loadCreatorOnboardingResume(client);
  if (resume.kind !== "creator_ready") notFound();
  let context, deal, workspace;
  try {
    deal = await loadCreatorRoomDeal(client, id, data.user.id);
    [context, workspace] = await Promise.all([
      loadCampaignRoomContext(client, deal.campaignId),
      getCreatorDealWorkspace(client, id.toLowerCase()),
    ]);
  }
  catch { notFound(); }
  if (!workspace) notFound();
  return <ProductAnalyticsProvider userId={data.user.id} role="creator">
    <div data-appearance={appearance}
      className={`role-desk role-desk--creator role-desk--${appearance} ${styles.scope}`}>
      <DeskNavigation role="creator" current="Deals" showWordmark identityName={resume.displayName}
        ready={{ Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
          Community: creatorCommunityPreviewReady(), Deals: true }} />
      <CampaignRoomView key={`${data.user.id.toLowerCase()}:${id.toLowerCase()}`} context={context} userId={data.user.id}
        reportsReady={contentReportsPreviewReady()}
        brandName={workspace.brand_display_name} brandHandle={workspace.brand_handle}
        appearance={appearance}
        backHref="/deals" canAnnounce={false}
        readOnlyOverride={deal.stage === "completed" || deal.stage === "read_only_archive"} />
    </div>
  </ProductAnalyticsProvider>;
}
