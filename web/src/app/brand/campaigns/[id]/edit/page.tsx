import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { BrandCampaignEditor } from "@/components/brand/brand-campaign-editor";
import { brandCampaignPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadCampaignSnapshot } from "@/lib/supabase/campaigns";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";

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
  if (error || !data.user) redirect("/");
  const resume = await loadBrandOnboardingResume(client, workspace).catch((cause: unknown) => {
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
  if (membership.data?.role !== "owner" || membership.data.revoked_at !== null) notFound();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const snapshot = await loadCampaignSnapshot(client, id, "latest");
  if (!snapshot || snapshot.campaign.brand_workspace_id !== resume.workspaceId ||
      snapshot.campaign.kind !== snapshot.kind || snapshot.version.kind !== snapshot.kind ||
      !["draft", "published", "paused"].includes(snapshot.campaign.state)) notFound();
  return <BrandCampaignEditor snapshot={snapshot} workspaceId={resume.workspaceId}
    brandName={resume.brandName} appearance={appearance} />;
}
