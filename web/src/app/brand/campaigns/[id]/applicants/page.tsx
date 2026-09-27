import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { BrandApplicants } from "@/components/brand/brand-applicants";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady, brandInboxPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadCampaignSnapshot } from "@/lib/supabase/campaigns";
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
  const { id } = await params;
  const { workspace } = await searchParams;
  if (!uuid.test(id) || !workspace || !uuid.test(workspace)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const membership = await client.from("brand_memberships")
    .select("revoked_at").eq("workspace_id", workspace)
    .eq("user_id", data.user.id).maybeSingle();
  if (membership.error) throw membership.error;
  if (!membership.data || membership.data.revoked_at !== null) notFound();
  const workspaceResult = await client.from("brand_workspaces")
    .select("profile_id").eq("id", workspace).maybeSingle();
  if (workspaceResult.error) throw workspaceResult.error;
  if (!workspaceResult.data) notFound();
  const profile = await client.from("profiles")
    .select("kind,display_name,published_at")
    .eq("id", workspaceResult.data.profile_id).maybeSingle();
  if (profile.error) throw profile.error;
  if (profile.data?.kind !== "brand" || !profile.data.published_at) notFound();
  const snapshot = await loadCampaignSnapshot(client, id, "published");
  if (!snapshot || snapshot.campaign.brand_workspace_id !== workspace ||
      snapshot.campaign.published_version !== snapshot.version.version ||
      snapshot.campaign.kind !== snapshot.version.kind) notFound();

  return <BrandApplicants campaignId={id} workspaceId={workspace}
    campaignVersion={snapshot.version.version} campaignTitle={snapshot.version.title || "Untitled campaign"}
    campaignKind={snapshot.kind} brandName={profile.data.display_name} appearance={appearance}
    ready={{
      Desk: brandDeskPreviewReady(), Campaigns: true,
      Creators: brandCreatorDiscoveryPreviewReady(), Contracts: brandContractsPreviewReady(),
      Inbox: brandInboxPreviewReady(),
    }} />;
}
