import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { CampaignRoomView } from "@/components/campaign-room";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { RoleWorkspaceHeader } from "@/components/desks/role-workspace-header";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady,
  brandCreatorDiscoveryPreviewReady, brandDeskPreviewReady,
  campaignRoomPreviewReady, contentReportsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { listActiveBrandInboxWorkspaces } from "@/lib/supabase/brand-private-inbox";
import { loadBrandCampaignRoomContext } from "@/lib/supabase/campaign-room";
import { validDealId } from "@/lib/supabase/deal-messages";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";
import styles from "@/components/brand/brand-inbox-workflows.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function BrandCampaignRoomPage({
  params, searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ workspace?: string }>;
}) {
  if (!campaignRoomPreviewReady()) notFound();
  const [{ id }, { workspace }] = await Promise.all([params, searchParams]);
  if (!validDealId(id) || !workspace || !validDealId(workspace)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const options = await listActiveBrandInboxWorkspaces(client, data.user.id);
  const selected = options.find((option) => option.id === workspace.toLowerCase());
  if (!selected) notFound();
  let context;
  try { context = await loadBrandCampaignRoomContext(client, selected.id, id); }
  catch { notFound(); }
  return <ProductAnalyticsProvider userId={data.user.id} role="brand">
    <div className={`role-desk role-desk--brand role-desk--${appearance} ${styles.roomPage}`}
      data-appearance={appearance}>
      <RoleWorkspaceHeader role="brand" name={selected.name}
        profileHref={`/app/brand/profile/edit?workspace=${encodeURIComponent(selected.id)}`}
        avatarUrl={null} notifications={null}/>
      <CampaignRoomView key={`${data.user.id.toLowerCase()}:${selected.id.toLowerCase()}:${id.toLowerCase()}`}
        reportsReady={contentReportsPreviewReady()}
        context={context} userId={data.user.id}
        appearance={appearance}
        backHref={`/brand/inbox?workspace=${encodeURIComponent(selected.id)}`}
        backLabel="Back to conversations" />
      <DeskNavigation role="brand" current="Inbox" workspaceId={selected.id} identityName={selected.name}
        ready={{ Desk: brandDeskPreviewReady(), Campaigns: brandCampaignPreviewReady(),
          Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(), Inbox: true }}/>
    </div>
  </ProductAnalyticsProvider>;
}
