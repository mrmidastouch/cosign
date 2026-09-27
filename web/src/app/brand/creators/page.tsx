import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { ConnectedBrandCreatorDiscovery } from "@/components/brand/brand-creator-discovery";
import {
  brandCampaignPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady, brandInboxPreviewReady, brandOutreachPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ workspace?: string }> };
const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

export default async function BrandCreatorDiscoveryPage({ searchParams }: PageProps) {
  if (!brandCreatorDiscoveryPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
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
    return <main className={`role-desk role-desk--brand role-desk--${appearance} brand-campaigns__chooser`}>
      <h1>Choose a Brand workspace</h1>
      <p>Select the workspace whose Creators you want to explore.</p>
      <ul>{resume.workspaces.map((option) => <li key={option.workspaceId}>
        <a href={`/brand/creators?workspace=${encodeURIComponent(option.workspaceId)}`}>
          {option.brandName}
        </a>
      </li>)}</ul>
    </main>;
  }
  if (resume.kind !== "brand_ready") notFound();
  return <ConnectedBrandCreatorDiscovery appearance={appearance} workspaceId={resume.workspaceId}
    brandName={resume.brandName}
    campaignsReady={brandCampaignPreviewReady()}
    contractsReady={brandContractsPreviewReady()}
    inboxReady={brandInboxPreviewReady()}
    outreachReady={brandOutreachPreviewReady()}
    deskReady={brandDeskPreviewReady()} />;
}
