import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { BrandApplicants } from "@/components/brand/brand-applicants";
import { BrandCampaignAccessBoundary } from "@/components/brand/brand-campaign-access-boundary";
import {
  brandApplicantDeepLinkPreviewReady, brandCampaignPreviewReady,
  brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady, brandInboxPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { campaignIntakeLabel } from "@/lib/campaign-intake";
import {
  getBrandApplicantDetail, isBrandApplicantAccessError, loadBrandApplicantAccess, loadBrandApplicantCampaignHeading,
} from "@/lib/supabase/brand-applicants";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

type PageProps = {
  params: Promise<{ id: string; applicationId: string }>;
  searchParams: Promise<{ workspace?: string }>;
};

export default async function BrandApplicantDetailPage({ params, searchParams }: PageProps) {
  if (!brandApplicantDeepLinkPreviewReady()) notFound();
  const { id, applicationId } = await params;
  const { workspace } = await searchParams;
  if (!uuid.test(id) || !uuid.test(applicationId) || !workspace || !uuid.test(workspace)) {
    notFound();
  }
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const access = await loadBrandApplicantAccess(client, data.user.id, workspace, id).catch((cause: unknown) => {
    if (isBrandApplicantAccessError(cause)) notFound();
    throw cause;
  });
  if (!access) notFound();
  const { campaign, canViewBudget, workspaceOwner } = access;
  const applicant = await getBrandApplicantDetail(client, id, applicationId).catch((cause: unknown) => {
    if (isBrandApplicantAccessError(cause)) notFound();
    throw cause;
  });
  if (!applicant) notFound();
  const [heading, savedAppearance, brandWorkspace] = await Promise.all([
    loadBrandApplicantCampaignHeading(client, id, applicant.campaign_version, canViewBudget),
    loadAppearance(client).catch(() => null),
    client.from("brand_workspaces").select("profile_id").eq("id", workspace).maybeSingle(),
  ]);
  if (!heading || heading.kind !== campaign.kind) notFound();
  if (brandWorkspace.error) throw brandWorkspace.error;
  if (!brandWorkspace.data) notFound();
  const profile = await client.from("profiles")
    .select("kind,display_name,published_at")
    .eq("id", brandWorkspace.data.profile_id).maybeSingle();
  if (profile.error) throw profile.error;
  if (profile.data?.kind !== "brand" || !profile.data.published_at) notFound();
  const appearance = savedAppearance ?? "system";
  return <BrandCampaignAccessBoundary
    key={`${data.user.id}:${workspace.toLowerCase()}:${id.toLowerCase()}:${workspaceOwner}:${canViewBudget}`}
    userId={data.user.id} workspaceId={workspace.toLowerCase()} campaignId={id.toLowerCase()}
    workspaceOwner={workspaceOwner} canReview canViewBudget={canViewBudget} appearance={appearance}>
    <ProductAnalyticsProvider userId={data.user.id} role="brand">
      <BrandApplicants key={`${data.user.id}:${workspace.toLowerCase()}:${id.toLowerCase()}:${applicationId.toLowerCase()}:${applicant.campaign_version}:${canViewBudget}`}
        campaignId={id.toLowerCase()} workspaceId={workspace.toLowerCase()}
        userId={data.user.id}
        campaignVersion={applicant.campaign_version}
        campaignTitle={heading.title || "Untitled campaign"}
        campaignKind={heading.kind}
        campaignStatus={campaign.state === "published" ? campaignIntakeLabel(
          campaign.application_intake, campaign.applications_close_at,
        ) : campaign.state === "paused" ? "Applications paused" : "Applications closed"}
        canViewBudget={canViewBudget}
        campaignCompensation={heading.compensation}
        campaignDeliverablesSummary={heading.deliverablesSummary}
        brandName={profile.data.display_name}
        appearance={appearance} ready={{
          Desk: brandDeskPreviewReady(), Campaigns: brandCampaignPreviewReady(),
          Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(),
          Inbox: brandInboxPreviewReady(),
        }} initialSelected={applicant} />
    </ProductAnalyticsProvider>
  </BrandCampaignAccessBoundary>;
}
