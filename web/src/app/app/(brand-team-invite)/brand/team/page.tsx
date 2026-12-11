import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { BrandTeamPage } from "@/components/brand/brand-team";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady, brandInboxPreviewReady, brandOwnershipTransferPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandTeamRoute({ searchParams }: {
  searchParams: Promise<{ workspace?: string }>;
}) {
  const { workspace } = await searchParams;
  if (!workspace || !uuid.test(workspace)) notFound();
  const client = await createServerSupabaseClient();
  const [appearance, resume] = await Promise.all([
    loadAppearance(client).catch(() => null),
    client.auth.getUser().then(async ({ data, error }) => {
      if (error || !data.user) return null;
      return loadBrandOnboardingResume(client, workspace.toLowerCase()).catch(() => null);
    }),
  ]);
  const ready = {
    Desk: brandDeskPreviewReady(),
    Campaigns: brandCampaignPreviewReady(),
    Creators: brandCreatorDiscoveryPreviewReady(),
    Contracts: brandContractsPreviewReady(),
    Inbox: brandInboxPreviewReady(),
    Team: true,
  };
  return <BrandTeamPage key={workspace.toLowerCase()}
    workspaceId={workspace.toLowerCase()} appearance={appearance ?? "system"}
    transferReady={brandOwnershipTransferPreviewReady()}
    workspaceName={resume && (resume.kind === "brand_ready" || resume.kind === "brand_draft")
      ? resume.brandName : null}
    navigationReady={ready}/>;
}
