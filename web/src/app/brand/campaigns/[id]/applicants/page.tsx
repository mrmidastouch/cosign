import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { BrandApplicants } from "@/components/brand/brand-applicants";
import { BrandCampaignAccessBoundary } from "@/components/brand/brand-campaign-access-boundary";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady, brandInboxPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { isBrandApplicantAccessError, loadBrandApplicantAccess, loadBrandApplicantCampaignHeading } from "@/lib/supabase/brand-applicants";
import { listBrandCampaignSummaries } from "@/lib/supabase/brand-campaign-summaries";
import { campaignIntakeLabel } from "@/lib/campaign-intake";
import { createShopMediaPreviewUrl } from "@/lib/supabase/shop-media";
import { loadAppearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ workspace?: string }>;
};
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandApplicantsPage({ params, searchParams }: PageProps) {
  if (!brandCampaignPreviewReady()) notFound();
  const { id: routeId } = await params;
  const { workspace: routeWorkspace } = await searchParams;
  if (!uuid.test(routeId) || !routeWorkspace || !uuid.test(routeWorkspace)) notFound();
  const id = routeId.toLowerCase();
  const workspace = routeWorkspace.toLowerCase();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const access = await loadBrandApplicantAccess(client, data.user.id, workspace, id).catch((cause: unknown) => {
    if (isBrandApplicantAccessError(cause)) notFound();
    throw cause;
  });
  if (!access || access.campaign.published_version === null) notFound();
  const { campaign, assignment, canViewBudget, workspaceOwner } = access;
  const campaignVersion = access.campaign.published_version;
  const workspaceResult = await client.from("brand_workspaces")
    .select("profile_id").eq("id", workspace).maybeSingle();
  if (workspaceResult.error) throw workspaceResult.error;
  if (!workspaceResult.data) notFound();
  const profile = await client.from("profiles")
    .select("kind,display_name,published_at")
    .eq("id", workspaceResult.data.profile_id).maybeSingle();
  if (profile.error) throw profile.error;
  if (profile.data?.kind !== "brand" || !profile.data.published_at) notFound();
  const [heading, savedAppearance, campaignPage, photo] = await Promise.all([
    loadBrandApplicantCampaignHeading(client, id, campaignVersion, canViewBudget),
    loadAppearance(client).catch(() => null),
    workspaceOwner ? listBrandCampaignSummaries(client, workspace, null, 50).catch(() => null) : null,
    campaign.kind === "tiktok_shop"
      ? client.from("campaign_shop_images").select("storage_path").eq("campaign_id", id)
        .eq("version", campaignVersion).order("position").limit(1).maybeSingle()
      : null,
  ]);
  if (!heading || heading.kind !== campaign.kind) notFound();
  const campaignImageUrl = photo?.data?.storage_path
    ? await createShopMediaPreviewUrl(client, id, photo.data.storage_path).catch(() => null)
    : null;
  const campaignSummary = assignment ?? campaignPage?.campaigns.find((row) => row.campaign_id.toLowerCase() === id);
  const campaignApplicantCount = campaignSummary?.published_version === campaignVersion
    ? campaignSummary.applicant_count : null;
  const appearance = savedAppearance ?? "system";

  return <BrandCampaignAccessBoundary
    key={`${data.user.id}:${workspace}:${id}:${workspaceOwner}:${canViewBudget}`}
    userId={data.user.id} workspaceId={workspace} campaignId={id}
    workspaceOwner={workspaceOwner} canReview canViewBudget={canViewBudget} appearance={appearance}>
    <ProductAnalyticsProvider userId={data.user.id} role="brand">
      <BrandApplicants key={`${data.user.id}:${workspace}:${id}:${campaignVersion}:${canViewBudget}`}
        campaignId={id} workspaceId={workspace} userId={data.user.id}
        campaignVersion={campaignVersion} campaignTitle={heading.title || "Untitled campaign"}
        campaignKind={heading.kind}
        campaignStatus={campaign.state === "published" ? campaignIntakeLabel(
          campaign.application_intake, campaign.applications_close_at,
        ) : campaign.state === "paused" ? "Applications paused" : "Applications closed"}
        canViewBudget={canViewBudget}
        campaignCompensation={heading.compensation} campaignImageUrl={campaignImageUrl}
        campaignDeliverablesSummary={heading.deliverablesSummary}
        campaignApplicantCount={campaignApplicantCount}
        brandName={profile.data.display_name} appearance={appearance}
        ready={{
          Desk: brandDeskPreviewReady(), Campaigns: true,
          Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(),
          Inbox: brandInboxPreviewReady(),
        }} />
    </ProductAnalyticsProvider>
  </BrandCampaignAccessBoundary>;
}
