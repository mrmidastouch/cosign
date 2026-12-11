import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { ConnectedBrandCampaigns } from "@/components/brand/brand-campaigns";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady, brandDeskPreviewReady,
  brandInboxPreviewReady, brandOutreachPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { listBrandCampaignSummaries } from "@/lib/supabase/brand-campaign-summaries";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";
import campaignStyles from "@/components/brand/brand-campaigns.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ workspace?: string; stage?: string }> };
const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandCampaignsPage({ searchParams }: PageProps) {
  if (!brandCampaignPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) return redirectToSignIn();
  const { workspace, stage } = await searchParams;
  if (workspace && !uuidPattern.test(workspace)) notFound();
  const appearancePromise = loadAppearance(client).catch(() => null).then((preference) => preference ?? "system");
  const resume = await loadBrandOnboardingResume(client, workspace).catch((cause: unknown) => {
    if (cause instanceof Error && cause.message === "Brand workspace is unavailable.") {
      notFound();
    }
    throw cause;
  });
  if (resume.kind === "choose_brand_workspace") {
    const appearance = await appearancePromise;
    return <ProductAnalyticsProvider userId={data.user.id} role="brand">
      <main className={`role-desk role-desk--brand role-desk--${appearance} brand-campaigns__chooser ${campaignStyles.chooser}`}>
        <WorkspacePageHeading className="workspace-page-heading--flush" eyebrow="Brand workspace" title="Choose a Brand workspace"
          description="Select the workspace whose campaigns you want to manage."/>
        <ul>{resume.workspaces.map((option) => <li key={option.workspaceId}>
          <a href={`/brand/campaigns?workspace=${encodeURIComponent(option.workspaceId)}`}>
            {option.brandName}
          </a>
        </li>)}</ul>
      </main>
    </ProductAnalyticsProvider>;
  }
  if (resume.kind !== "brand_ready") notFound();
  const [membership, campaignPage, appearance] = await Promise.all([
    client.from("brand_memberships").select("role,revoked_at")
      .eq("workspace_id", resume.workspaceId).eq("user_id", data.user.id).maybeSingle(),
    listBrandCampaignSummaries(client, resume.workspaceId).catch(() => null),
    appearancePromise,
  ]);
  if (membership.error) throw membership.error;
  if (!membership.data || membership.data.revoked_at !== null) notFound();
  const workspaceOwner = membership.data.role === "owner";
  const initialPage = campaignPage && {
    ...campaignPage,
    campaigns: campaignPage.campaigns.filter((campaign) => workspaceOwner || campaign.view_campaigns_visible === true),
  };
  return <ProductAnalyticsProvider userId={data.user.id} role="brand">
    <ConnectedBrandCampaigns key={`${data.user.id}:${resume.workspaceId}`}
      appearance={appearance} workspaceId={resume.workspaceId} userId={data.user.id} initialPage={initialPage}
      workspaceOwner={workspaceOwner}
      brandName={resume.brandName} inboxReady={brandInboxPreviewReady()}
      creatorsReady={brandCreatorDiscoveryPreviewReady()}
      contractsReady={brandContractsPreviewReady()}
      deskReady={brandDeskPreviewReady()} inviteOnlyReady={brandOutreachPreviewReady()}
      initialStage={stage === "drafts" ? "drafts" : "all"} />
  </ProductAnalyticsProvider>;
}
