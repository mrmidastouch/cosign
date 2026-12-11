import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { BrandCampaignCloseListing } from "@/components/brand/brand-campaign-close-listing";
import { BrandCampaignOverview, type CampaignOverviewModel } from "@/components/brand/brand-campaign-overview";
import { BrandCampaignAccessBoundary } from "@/components/brand/brand-campaign-access-boundary";
import { brandCampaignEditorMode } from "@/lib/brand-campaign-editor-access";
import { applicationsOpen, campaignIntakeLabel } from "@/lib/campaign-intake";
import { brandCampaignPreviewReady, brandCampaignReportsPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady, brandInboxPreviewReady } from "@/lib/onboarding-preview-gate";
import { formatMinorCurrency } from "@/lib/money-format.mjs";
import { createShopMediaPreviewUrl } from "@/lib/supabase/shop-media";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadCampaignSnapshot } from "@/lib/supabase/campaigns";
import { findAssignedBrandCampaignSummary, listBrandCampaignSummaries } from "@/lib/supabase/brand-campaign-summaries";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ workspace?: string }>;
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const states: Record<string, string> = {
  draft: "Draft", pending_checks: "Pending checks", published: "Published",
  paused: "Paused", filled_or_closed: "Closed", archived: "Archived", removed: "Removed",
};
const kinds = { tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads" } as const;

function deadlineLabel(value: string | null): string {
  if (!value) return "Not set";
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) return "Not set";
  return new Intl.DateTimeFormat("en-US", { month: "short", day: "numeric", year: "numeric", timeZone: "UTC" }).format(date);
}

function compensationLabel(snapshot: Awaited<ReturnType<typeof loadCampaignSnapshot>>): string {
  if (!snapshot) return "To be agreed";
  const flat = formatMinorCurrency(snapshot.version.flat_pay_minor, snapshot.version.currency_code, "en-US");
  const terms = [flat ? `${flat} flat fee` : null, snapshot.version.commission_terms,
    snapshot.version.product_terms, snapshot.version.reimbursement_terms]
    .filter((part): part is string => typeof part === "string" && part.trim().length > 0);
  return terms.join(" · ") || "To be agreed";
}

export default async function BrandCampaignOverviewPage({ params, searchParams }: PageProps) {
  if (!brandCampaignPreviewReady()) notFound();
  const { id: routeId } = await params;
  const { workspace } = await searchParams;
  if (!uuid.test(routeId) || (workspace && !uuid.test(workspace))) notFound();
  const id = routeId.toLowerCase();

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const [appearance, resume] = await Promise.all([
    loadAppearance(client).catch(() => null),
    loadBrandOnboardingResume(client, workspace?.toLowerCase()).catch((cause: unknown) => {
      if (cause instanceof Error && cause.message === "Brand workspace is unavailable.") notFound();
      throw cause;
    }),
  ]);
  if (resume.kind !== "brand_ready") notFound();

  const membership = await client.from("brand_memberships")
    .select("role,revoked_at").eq("workspace_id", resume.workspaceId)
    .eq("user_id", data.user.id).maybeSingle();
  if (membership.error) throw membership.error;
  if (!membership.data || membership.data.revoked_at !== null) notFound();
  const isOwner = membership.data.role === "owner";
  const assignment = isOwner ? null : await findAssignedBrandCampaignSummary(client, resume.workspaceId, id);
  if (!isOwner && !assignment) notFound();

  const [snapshot, summaries] = await Promise.all([
    loadCampaignSnapshot(client, id, "published_or_latest"),
    isOwner ? listBrandCampaignSummaries(client, resume.workspaceId, null, 50).catch(() => null) : null,
  ]);
  if (!snapshot || snapshot.campaign.brand_workspace_id !== resume.workspaceId ||
      snapshot.campaign.kind !== snapshot.kind || snapshot.version.kind !== snapshot.kind ||
      !(snapshot.campaign.state in states)) notFound();
  const summary = assignment ?? summaries?.campaigns.find((campaign) => campaign.campaign_id === id);

  const { campaign, version } = snapshot;
  const canEdit = Boolean(brandCampaignEditorMode(isOwner, snapshot.kind, campaign.state, assignment));
  const canReview = campaign.visibility === "public" && campaign.published_version !== null &&
    (isOwner || summary?.review_applications_visible === true);
  const canViewBudget = isOwner || summary?.budget_visible === true;
  const now = new Date();

  const intakeLabel = campaign.state === "published"
    ? campaignIntakeLabel(campaign.application_intake, campaign.applications_close_at, now)
    : states[campaign.state];
  const imageUrls = snapshot.kind === "tiktok_shop"
    ? (await Promise.all(snapshot.productImages.slice(0, 3).map(async (image) => {
        try { return await createShopMediaPreviewUrl(client, id, image.storage_path); }
        catch { return null; }
      }))).filter((url): url is string => url !== null)
    : [];
  const view: CampaignOverviewModel = {
    campaignId: id,
    workspaceId: resume.workspaceId,
    brandName: resume.brandName,
    title: version.title?.trim() || "Untitled campaign",
    kind: snapshot.kind,
    kindLabel: kinds[snapshot.kind],
    state: campaign.state as CampaignOverviewModel["state"],
    stateLabel: states[campaign.state],
    intakeLabel,
    acceptingApplications: campaign.state === "published" &&
      applicationsOpen(campaign.application_intake, campaign.applications_close_at, now),
    hasUnpublishedEdits: canEdit && campaign.latest_version > version.version,
    compensation: canViewBudget ? compensationLabel(snapshot) : "Unavailable",
    deadline: deadlineLabel(version.due_at),
    visibility: campaign.visibility === "invite_only" ? "Invite-only" : "Public",
    brief: version.brief?.trim() || version.requirements?.trim() || "",
    deliverablesSummary: version.deliverables_summary?.trim() || "",
    deliverables: version.deliverable_items.map((item) => ({
      title: item.title,
      instructions: item.instructions?.trim() || null,
    })),
    imageUrls,
    applicantCount: canReview ? summary?.applicant_count ?? null : null,
  };

  return <BrandCampaignAccessBoundary
    key={`${data.user.id}:${resume.workspaceId}:${id}:${isOwner}:${canEdit}:${canReview}:${canViewBudget}`}
    userId={data.user.id} workspaceId={resume.workspaceId} campaignId={id}
    workspaceOwner={isOwner} canEdit={canEdit} canReview={canReview} canViewBudget={canViewBudget}
    appearance={appearance ?? "system"}>
    <ProductAnalyticsProvider userId={data.user.id} role="brand">
      <BrandCampaignOverview data={view} appearance={appearance ?? "system"} canEdit={canEdit} canReview={canReview}
        reportReady={brandCampaignReportsPreviewReady()}
        listingAction={isOwner && campaign.published_version && (campaign.state === "published" || campaign.state === "paused")
          ? <BrandCampaignCloseListing key={`${data.user.id}:${id}:${campaign.published_version}:${campaign.state}`}
            campaignId={id} workspaceId={resume.workspaceId} userId={data.user.id}
            expectedState={campaign.state} publishedVersion={campaign.published_version}
            applicantsHref={canReview ? `/brand/campaigns/${id}/applicants?workspace=${resume.workspaceId}` : undefined} />
          : undefined}
        ready={{ Desk: brandDeskPreviewReady(), Creators: brandCreatorDiscoveryPreviewReady(),
          Contracts: brandContractsPreviewReady(), Inbox: brandInboxPreviewReady() }} />
    </ProductAnalyticsProvider>
  </BrandCampaignAccessBoundary>;
}
