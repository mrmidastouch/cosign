import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { ConnectedBrandCreatorDiscovery } from "@/components/brand/brand-creator-discovery";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady, brandInboxPreviewReady, brandOutreachPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";
import campaignStyles from "@/components/brand/brand-campaigns.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ workspace?: string }> };
const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandCreatorDiscoveryPage({ searchParams }: PageProps) {
  if (!brandCreatorDiscoveryPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const { workspace } = await searchParams;
  if (workspace && !uuidPattern.test(workspace)) notFound();
  const resume = await loadBrandOnboardingResume(client, workspace).catch((cause: unknown) => {
    if (cause instanceof Error && cause.message === "Brand workspace is unavailable.") {
      notFound();
    }
    throw cause;
  });
  if (resume.kind === "choose_brand_workspace") {
    return <ProductAnalyticsProvider userId={data.user.id} role="brand">
      <main className={`role-desk role-desk--brand role-desk--${appearance} brand-campaigns__chooser ${campaignStyles.chooser}`}>
        <WorkspacePageHeading className="workspace-page-heading--flush" eyebrow="Brand workspace" title="Choose a Brand workspace"
          description="Select the workspace whose Creators you want to explore."/>
        <ul>{resume.workspaces.map((option) => <li key={option.workspaceId}>
          <a href={`/brand/creators?workspace=${encodeURIComponent(option.workspaceId)}`}>
            {option.brandName}
          </a>
        </li>)}</ul>
      </main>
    </ProductAnalyticsProvider>;
  }
  if (resume.kind !== "brand_ready") notFound();
  return <ProductAnalyticsProvider userId={data.user.id} role="brand">
    <ConnectedBrandCreatorDiscovery appearance={appearance} workspaceId={resume.workspaceId}
      userId={data.user.id}
      brandName={resume.brandName}
      campaignsReady={brandCampaignPreviewReady()}
      contractsReady={brandContractsPreviewReady()}
      inboxReady={brandInboxPreviewReady()}
      outreachReady={brandOutreachPreviewReady()}
      deskReady={brandDeskPreviewReady()} />
  </ProductAnalyticsProvider>;
}
