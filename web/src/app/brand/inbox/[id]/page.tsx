import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { DealConversation } from "@/components/deals/deal-conversation";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { RoleWorkspaceHeader } from "@/components/desks/role-workspace-header";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { DealDeliverablesPanel } from "@/components/deals/deal-deliverables-panel";
import { BrandCampaignPostLinks } from "@/components/deals/campaign-post-tracking";
import { DealPaymentStatusPanel } from "@/components/deals/deal-payment-status-panel";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady,
  brandCreatorDiscoveryPreviewReady, brandDeskPreviewReady,
  brandInboxPreviewReady, contentReportsPreviewReady, dealReviewsPreviewReady, dealCompletionDisputesPreviewReady,
} from "@/lib/onboarding-preview-gate";
import {
  listActiveBrandInboxWorkspaces, loadBrandDealConversationContext,
} from "@/lib/supabase/brand-private-inbox";
import { parseDealMessageNotice, validDealId, type DealMessageNoticeQuery } from "@/lib/supabase/deal-messages";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";
import styles from "@/components/brand/brand-inbox-workflows.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function BrandConversationPage({
  params, searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<DealMessageNoticeQuery & { workspace?: string; dispute?: string | string[]; postNotice?: string | string[] }>;
}) {
  if (!brandInboxPreviewReady()) notFound();
  const [{ id }, query] = await Promise.all([params, searchParams]);
  const { workspace, dispute, postNotice } = query;
  if (!validDealId(id) || !workspace || !validDealId(workspace)) notFound();
  if (dispute !== undefined && (typeof dispute !== "string" || !validDealId(dispute))) notFound();
  if (postNotice !== undefined && (typeof postNotice !== "string" || !validDealId(postNotice))) notFound();
  let messageNotice;
  try { messageNotice = parseDealMessageNotice(query); }
  catch { notFound(); }
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const options = await listActiveBrandInboxWorkspaces(client, data.user.id);
  const selected = options.find((option) => option.id === workspace.toLowerCase());
  if (!selected) notFound();
  let context: { campaignId: string; creatorName: string; campaignTitle: string };
  try { context = await loadBrandDealConversationContext(client, selected.id, id); }
  catch { notFound(); }
  return <ProductAnalyticsProvider userId={data.user.id} role="brand">
    <div className={`role-desk role-desk--brand role-desk--${appearance} ${styles.conversationPage}`}
      data-appearance={appearance}>
      <RoleWorkspaceHeader role="brand" name={selected.name}
        profileHref={`/app/brand/profile/edit?workspace=${encodeURIComponent(selected.id)}`}
        avatarUrl={null} notifications={null}/>
      <main className={styles.conversationLayout}>
        <DealConversation key={`${data.user.id.toLowerCase()}:${selected.id.toLowerCase()}:${id.toLowerCase()}`}
          dealId={id.toLowerCase()} userId={data.user.id}
          appearance={appearance}
          expectedWorkspaceId={selected.id}
          messageNotice={messageNotice ? { ...messageNotice, campaignId: context.campaignId } : undefined}
          reviewsReady={dealReviewsPreviewReady()}
          reportsReady={contentReportsPreviewReady()}
          campaignRoomHref={`/brand/inbox/room/${encodeURIComponent(context.campaignId)}?workspace=${encodeURIComponent(selected.id)}`}
          heading={context.creatorName} subheading={context.campaignTitle}
          backHref={`/brand/inbox?workspace=${encodeURIComponent(selected.id)}`}
          backLabel="Back to conversations"
          agreementHref={`/brand/contracts?workspace=${encodeURIComponent(selected.id)}&deal=${encodeURIComponent(id.toLowerCase())}`}
          detailsClassName={styles.conversationDetails}
          details={<>
            <DealDeliverablesPanel dealId={id.toLowerCase()} userId={data.user.id} role="brand"
              appearance={appearance} />
            <BrandCampaignPostLinks key={postNotice ?? "all-posts"} dealID={id.toLowerCase()} userID={data.user.id}
              noticeId={postNotice?.toLowerCase()} />
            <DealPaymentStatusPanel dealId={id.toLowerCase()} userId={data.user.id}
              role="brand" expectedWorkspaceId={selected.id} disputesReady={dealCompletionDisputesPreviewReady()}
              disputeNotificationId={dispute?.toLowerCase()} />
          </>} />
      </main>
      <DeskNavigation role="brand" current="Inbox" workspaceId={selected.id} identityName={selected.name}
        ready={{ Desk: brandDeskPreviewReady(), Campaigns: brandCampaignPreviewReady(),
          Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(), Inbox: true }}/>
    </div>
  </ProductAnalyticsProvider>;
}
