import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { BrandCampaignReportPage } from "@/components/brand/brand-campaign-report";
import {
  brandCampaignReportsPreviewReady, brandContractsPreviewReady, brandCreatorDiscoveryPreviewReady,
  brandDeskPreviewReady, brandInboxPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { brandCampaignReportDenied, campaignReportId, loadBrandCampaignReport } from "@/lib/supabase/brand-campaign-report";
import { loadBrandOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { requireAccountSection } from "@/lib/supabase/require-account-section";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "Campaign report · Cosign", robots: { index: false, follow: false } };

export default async function CampaignReportRoute({ params, searchParams }: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ workspace?: string | string[] }>;
}) {
  if (!brandCampaignReportsPreviewReady()) notFound();
  const [{ id }, { workspace }] = await Promise.all([params, searchParams]);
  if (!campaignReportId.test(id) || (workspace !== undefined
      && (typeof workspace !== "string" || !campaignReportId.test(workspace)))) notFound();

  const { client, user } = await requireAccountSection("brand");
  const resume = await loadBrandOnboardingResume(client, workspace?.toLowerCase()).catch((cause: unknown) => {
    if (cause instanceof Error && cause.message === "Brand workspace is unavailable.") notFound();
    throw cause;
  });
  if (resume.kind !== "brand_ready") notFound();

  const [report, appearance] = await Promise.all([
    loadBrandCampaignReport(client, resume.workspaceId, id).catch((cause: unknown) => {
      if (brandCampaignReportDenied(cause)
          || (cause && typeof cause === "object" && "code" in cause && cause.code === "PGRST202")) notFound();
      return null;
    }),
    loadAppearance(client).catch(() => null),
  ]);
  return <BrandCampaignReportPage key={`${user.id}:${resume.workspaceId}:${id.toLowerCase()}`}
    userId={user.id} campaignId={id.toLowerCase()} workspaceId={resume.workspaceId}
    brandName={resume.brandName} initialReport={report} appearance={appearance ?? "system"}
    ready={{ Desk: brandDeskPreviewReady(), Campaigns: true, Creators: brandCreatorDiscoveryPreviewReady(),
      Contracts: brandContractsPreviewReady(), Inbox: brandInboxPreviewReady() }} />;
}
