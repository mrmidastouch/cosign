import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import CampaignDetailPage from "@/components/campaigns/campaign-detail-page";
import { ProductAnalyticsProvider } from "@/components/analytics/product-analytics-provider";
import { boardPreviewReady } from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ version?: string | string[] }>;
};

export default async function CreatorCampaignDetailRoute(props: PageProps) {
  if (!boardPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) redirect("/");
  const resume = await loadCreatorOnboardingResume(client);
  if (resume.kind !== "creator_ready" && resume.kind !== "creator_draft") notFound();
  return <ProductAnalyticsProvider userId={data.user.id} role="creator">
    <CampaignDetailPage {...props} returnHref="/board" />
  </ProductAnalyticsProvider>;
}
