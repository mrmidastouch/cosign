import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { DealConversation } from "@/components/deals/deal-conversation";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { contentReportsPreviewReady, dealChatPreviewReady, dealReviewsPreviewReady, dealCompletionDisputesPreviewReady, creatorDeskPreviewReady, boardPreviewReady,
  creatorCommunityPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { parseDealMessageNotice, validDealId, type DealMessageNoticeQuery } from "@/lib/supabase/deal-messages";
import { getCreatorDealWorkspace } from "@/lib/supabase/creator-deal-workspace";
import { parseCompletionNotice } from "@/lib/supabase/creator-completion-notice";
import { CreatorCompletionNotice } from "@/components/deals/creator-completion-notice";
import { loadAppearance } from "@/lib/supabase/appearance";
import styles from "./creator-conversation.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function DealMessagesPage({
  params, searchParams,
}: { params: Promise<{ id: string }>; searchParams: Promise<DealMessageNoticeQuery & { completionNotice?: string | string[]; completionRequest?: string | string[] }> }) {
  if (!dealChatPreviewReady()) notFound();
  const [{ id }, query] = await Promise.all([params, searchParams]);
  if (!validDealId(id)) notFound();
  let messageNotice;
  let completionNotice;
  try {
    messageNotice = parseDealMessageNotice(query);
    completionNotice = parseCompletionNotice(query);
    if (messageNotice && completionNotice) notFound();
  }
  catch { notFound(); }
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) return redirectToSignIn();
  const [resume, savedAppearance] = await Promise.all([
    loadCreatorOnboardingResume(client),
    loadAppearance(client).catch(() => null),
  ]);
  if (resume.kind !== "creator_ready") notFound();
  const appearance = savedAppearance ?? "system";
  let workspace;
  try { workspace = await getCreatorDealWorkspace(client, id.toLowerCase()); }
  catch { notFound(); }
  if (!workspace) notFound();
  const agreementHref = `/deals/${id.toLowerCase()}#deal-agreement`;
  const formatLabel = workspace.campaign_type === "tiktok_shop" ? "TikTok Shop"
    : workspace.campaign_type === "meta_ads" ? "Meta Ads" : "UGC";
  return <ProductAnalyticsProvider userId={data.user.id} role="creator">
    <div data-appearance={appearance}
      className={`role-desk role-desk--creator role-desk--${appearance} ${styles.scope}`}>
      <DeskNavigation role="creator" current="Deals" showWordmark identityName={resume.displayName}
        ready={{ Desk: creatorDeskPreviewReady(), Board: boardPreviewReady(),
          Community: creatorCommunityPreviewReady(), Deals: true }} />
      <div className={styles.page}>
        {completionNotice && <CreatorCompletionNotice key={`${data.user.id.toLowerCase()}:${id.toLowerCase()}:${completionNotice.notificationId}:${completionNotice.requestId}`}
          dealId={id.toLowerCase()} userId={data.user.id}
          target={completionNotice} className={styles.completionNotice} />}
        <DealConversation key={`${data.user.id.toLowerCase()}:${id.toLowerCase()}`}
          dealId={id.toLowerCase()} userId={data.user.id}
          messageNotice={messageNotice ? { ...messageNotice, campaignId: workspace.campaign_id } : undefined}
          backHref="/deals" backLabel="Back to conversations"
          heading={workspace.brand_display_name}
          subheading={workspace.title || "Private to this deal"}
          reportsReady={contentReportsPreviewReady()}
          conversationTitle="Conversation" appearance={appearance} />
        <aside className={styles.details} aria-label="Deal details">
          <h2>Deal details</h2>
          {workspace.title && <section>
            <span>Campaign</span>
            <strong>{workspace.title}</strong>
          </section>}
          <section>
            <span>Brand</span>
            <strong>{workspace.brand_display_name}</strong>
            <small>@{workspace.brand_handle}</small>
          </section>
          <section>
            <span>Format</span>
            <strong>{formatLabel}</strong>
          </section>
          <Link className={styles.agreementLink} href={agreementHref}>
            Agreement <span aria-hidden="true">↗</span>
          </Link>
          {dealCompletionDisputesPreviewReady() && workspace.deal_stage === "brand_dispute" &&
            <Link className={styles.agreementLink} href={`/deals/${workspace.deal_id}#deal-completion-dispute`}>
              Completion dispute <span aria-hidden="true">↗</span>
            </Link>}
          {dealReviewsPreviewReady() && workspace.deal_stage === "completed" &&
            <Link className={styles.agreementLink} href={`/deals/${workspace.deal_id}#deal-review`}>
              Campaign review <span aria-hidden="true">↗</span>
            </Link>}
        </aside>
      </div>
    </div>
  </ProductAnalyticsProvider>;
}
