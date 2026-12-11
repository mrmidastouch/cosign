import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { BrandContracts } from "@/components/brand/brand-contracts";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import contractStyles from "@/components/brand/brand-contracts.module.css";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady,
  brandBillingPreviewReady, brandCreatorDiscoveryPreviewReady, brandDeskPreviewReady,
  brandInboxPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { listActiveBrandInboxWorkspaces } from "@/lib/supabase/brand-private-inbox";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandContractsPage({
  searchParams,
}: { searchParams: Promise<{ workspace?: string; deal?: string }> }) {
  if (!brandContractsPreviewReady()) notFound();
  const { workspace, deal } = await searchParams;
  if ((workspace && !uuid.test(workspace)) || (deal && !uuid.test(deal))
      || (deal && !workspace)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const workspaces = await listActiveBrandInboxWorkspaces(client, data.user.id);
  if (workspaces.length === 0) notFound();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  if (!workspace && workspaces.length > 1) {
    return <main className={`role-desk role-desk--brand role-desk--${appearance} brand-contracts__chooser ${contractStyles.chooser}`}>
      <WorkspacePageHeading className="workspace-page-heading--flush" eyebrow="Brand workspace" title="Choose a Brand workspace"
        description="Select the workspace whose contract drafts you want to manage."/>
      <ul>{workspaces.map((option) => <li key={option.id}>
        <a href={`/brand/contracts?workspace=${encodeURIComponent(option.id)}`}>
          {option.name}
        </a>
      </li>)}</ul>
    </main>;
  }
  const selected = workspace
    ? workspaces.find((option) => option.id === workspace.toLowerCase())
    : workspaces[0];
  if (!selected) notFound();
  return <BrandContracts key={selected.id} workspaceId={selected.id} userId={data.user.id} brandName={selected.name}
    initialDealId={deal?.toLowerCase()}
    campaignsReady={brandCampaignPreviewReady()}
    creatorsReady={brandCreatorDiscoveryPreviewReady()}
    inboxReady={brandInboxPreviewReady()}
    billingReady={brandBillingPreviewReady()}
    appearance={appearance}
    deskReady={brandDeskPreviewReady()} />;
}
