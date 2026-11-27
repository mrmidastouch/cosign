import { notFound } from "next/navigation";
import { BrandCampaignOverview, type CampaignOverviewModel } from "@/components/brand/brand-campaign-overview";

export const dynamic = "force-dynamic";
export const metadata = { robots: { index: false, follow: false } };

const preview: CampaignOverviewModel = {
  campaignId: "00000000-0000-4000-8000-000000000001",
  workspaceId: "00000000-0000-4000-8000-000000000002",
  brandName: "Cosign QA Studio",
  title: "Skincare campaign",
  kind: "ugc",
  kindLabel: "UGC",
  state: "published",
  stateLabel: "Published",
  intakeLabel: "Accepting applications",
  acceptingApplications: true,
  compensation: "$125.00 flat fee",
  deadline: "Nov 12, 2026",
  visibility: "Public",
  brief: "One short-form video showcasing a daily moisturizer. Focus on everyday use, texture, and results. Keep it natural and authentic.",
  deliverablesSummary: "One 15–60 second TikTok video, with a caption.",
  deliverables: [
    { title: "1 × 15–60s TikTok video", instructions: "Caption included" },
  ],
  imageUrls: [],
  applicantCount: 12,
};

export default function LocalCampaignWorkspacePreviewPage() {
  if (process.env.NODE_ENV !== "development") notFound();
  return <BrandCampaignOverview data={preview} appearance="dark" preview />;
}
