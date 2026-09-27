import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { BrandApplicants } from "@/components/brand/brand-applicants";
import {
  brandApplicantDeepLinkPreviewReady, brandCampaignPreviewReady,
  brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady, brandInboxPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { getBrandApplicantDetail } from "@/lib/supabase/brand-applicants";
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
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const membership = await client.from("brand_memberships")
    .select("revoked_at").eq("workspace_id", workspace)
    .eq("user_id", data.user.id).maybeSingle();
  if (membership.error) throw membership.error;
  if (!membership.data || membership.data.revoked_at !== null) notFound();
  const campaign = await client.from("campaigns")
    .select("brand_workspace_id,kind").eq("id", id).maybeSingle();
  if (campaign.error) throw campaign.error;
  if (!campaign.data || campaign.data.brand_workspace_id !== workspace.toLowerCase()) {
    notFound();
  }
  const applicant = await getBrandApplicantDetail(client, id, applicationId);
  if (!applicant) notFound();
  const version = await client.from("campaign_versions")
    .select("kind,title").eq("campaign_id", id)
    .eq("version", applicant.campaign_version).maybeSingle();
  if (version.error) throw version.error;
  if (!version.data || version.data.kind !== campaign.data.kind) notFound();
  const brandWorkspace = await client.from("brand_workspaces")
    .select("profile_id").eq("id", workspace).maybeSingle();
  if (brandWorkspace.error) throw brandWorkspace.error;
  if (!brandWorkspace.data) notFound();
  const profile = await client.from("profiles")
    .select("kind,display_name,published_at")
    .eq("id", brandWorkspace.data.profile_id).maybeSingle();
  if (profile.error) throw profile.error;
  if (profile.data?.kind !== "brand" || !profile.data.published_at) notFound();

  return <BrandApplicants campaignId={id.toLowerCase()} workspaceId={workspace.toLowerCase()}
    campaignVersion={applicant.campaign_version}
    campaignTitle={version.data.title || "Untitled campaign"}
    campaignKind={version.data.kind} brandName={profile.data.display_name}
    appearance={appearance} ready={{
      Desk: brandDeskPreviewReady(), Campaigns: brandCampaignPreviewReady(),
      Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(),
      Inbox: brandInboxPreviewReady(),
    }} initialSelected={applicant} />;
}
