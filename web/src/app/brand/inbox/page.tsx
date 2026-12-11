import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { BrandPrivateInbox } from "@/components/brand/brand-private-inbox";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import inboxStyles from "@/components/brand/brand-private-inbox.module.css";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady, brandDeskPreviewReady,
  brandInboxPreviewReady, campaignRoomPreviewReady,
  brandNotificationsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { listActiveBrandInboxWorkspaces } from "@/lib/supabase/brand-private-inbox";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandInboxPage({
  searchParams,
}: { searchParams: Promise<{ workspace?: string }> }) {
  if (!brandInboxPreviewReady()) notFound();
  const { workspace } = await searchParams;
  if (workspace && !uuid.test(workspace)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const options = await listActiveBrandInboxWorkspaces(client, data.user.id);
  if (options.length === 0) notFound();
  if (!workspace && options.length > 1) {
    return <ProductAnalyticsProvider userId={data.user.id} role="brand">
      <main className={`role-desk role-desk--brand role-desk--${appearance} brand-campaigns__chooser ${inboxStyles.chooser}`}>
        <WorkspacePageHeading className="workspace-page-heading--flush" eyebrow="Brand workspace" title="Choose a Brand workspace"
          description="Select the workspace whose conversations you want to see."/>
        <ul>{options.map((option) => <li key={option.id}>
          <a href={`/brand/inbox?workspace=${encodeURIComponent(option.id)}`}>
            {option.name}
          </a>
        </li>)}</ul>
      </main>
    </ProductAnalyticsProvider>;
  }
  const selected = workspace
    ? options.find((option) => option.id === workspace.toLowerCase())
    : options[0];
  if (!selected) notFound();
  return <ProductAnalyticsProvider userId={data.user.id} role="brand">
    <BrandPrivateInbox key={`${data.user.id}:${selected.id}`} appearance={appearance} userId={data.user.id}
      workspaceId={selected.id} brandName={selected.name}
      campaignReady={brandCampaignPreviewReady()}
      creatorsReady={brandCreatorDiscoveryPreviewReady()}
      contractsReady={brandContractsPreviewReady()}
      deskReady={brandDeskPreviewReady()}
      roomReady={campaignRoomPreviewReady()}
      notificationsReady={brandNotificationsPreviewReady()} />
  </ProductAnalyticsProvider>;
}
