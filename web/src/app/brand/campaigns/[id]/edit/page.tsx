import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { BrandCampaignEditor } from "@/components/brand/brand-campaign-editor";
import { BrandCampaignAccessBoundary } from "@/components/brand/brand-campaign-access-boundary";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { brandCampaignEditorMode, delegatedEditorSnapshot } from "@/lib/brand-campaign-editor-access";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady, brandInboxPreviewReady, brandOutreachPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCampaignSnapshot } from "@/lib/supabase/campaigns";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";
import { findAssignedBrandCampaignSummary } from "@/lib/supabase/brand-campaign-summaries";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ workspace?: string }>;
};
const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandCampaignEditPage({ params, searchParams }: PageProps) {
  if (!brandCampaignPreviewReady()) notFound();
  const { id } = await params;
  const { workspace } = await searchParams;
  if (!uuidPattern.test(id) || (workspace && !uuidPattern.test(workspace))) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  const resume = await loadBrandOnboardingResume(client, workspace?.toLowerCase()).catch((cause: unknown) => {
    if (cause instanceof Error && cause.message === "Brand workspace is unavailable.") notFound();
    throw cause;
  });
  if (resume.kind !== "brand_ready") notFound();
  const membership = await client.from("brand_memberships")
    .select("role,revoked_at")
    .eq("workspace_id", resume.workspaceId)
    .eq("user_id", data.user.id)
    .maybeSingle();
  if (membership.error) throw membership.error;
  if (!membership.data || membership.data.revoked_at !== null) notFound();
  const workspaceOwner = membership.data.role === "owner";
  const assignment = workspaceOwner ? null : await findAssignedBrandCampaignSummary(client, resume.workspaceId, id);
  if (!workspaceOwner && (!assignment || !brandCampaignEditorMode(false, assignment.campaign_type,
      assignment.campaign_state, assignment))) notFound();
  const [appearance, snapshot] = await Promise.all([
    loadAppearance(client).catch(() => null).then((mode) => mode ?? "system"),
    loadCampaignSnapshot(client, id, "latest"),
  ]);
  if (!snapshot || snapshot.campaign.brand_workspace_id !== resume.workspaceId ||
      snapshot.campaign.kind !== snapshot.kind || snapshot.version.kind !== snapshot.kind) notFound();
  const closedOwner = workspaceOwner && snapshot.campaign.state === "filled_or_closed";
  const editMode = closedOwner ? "owner"
    : brandCampaignEditorMode(workspaceOwner, snapshot.kind, snapshot.campaign.state, assignment);
  if (!editMode) notFound();
  return <BrandCampaignAccessBoundary key={`${data.user.id}:${resume.workspaceId}:${id}:${editMode}`}
    userId={data.user.id} workspaceId={resume.workspaceId} campaignId={snapshot.campaign.id}
    workspaceOwner={workspaceOwner} canEdit={!closedOwner} appearance={appearance}>
    <ProductAnalyticsProvider userId={data.user.id} role="brand">
      <BrandCampaignEditor snapshot={editMode === "owner" ? snapshot : delegatedEditorSnapshot(snapshot)}
        editMode={editMode} workspaceId={resume.workspaceId}
        userId={data.user.id}
        brandName={resume.brandName} appearance={appearance} inviteOnlyReady={brandOutreachPreviewReady()}
        ready={{
          Desk: brandDeskPreviewReady(), Campaigns: true,
          Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(),
          Inbox: brandInboxPreviewReady(),
        }} />
    </ProductAnalyticsProvider>
  </BrandCampaignAccessBoundary>;
}
