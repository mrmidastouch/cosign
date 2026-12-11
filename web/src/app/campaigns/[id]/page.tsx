import type { Metadata } from "next";
import CampaignDetailPage from "@/components/campaigns/campaign-detail-page";
import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";
import { createAnonymousSupabaseClient } from "@/lib/supabase/public-profiles";
import { getPublicCampaignDetail } from "@/lib/supabase/public-campaign-detail";
import styles from "../../home.module.css";

export const dynamic = "force-dynamic";

type PageProps = {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ version?: string | string[] }>;
};

export async function generateMetadata({ params, searchParams }: PageProps): Promise<Metadata> {
  const [{ id }, query] = await Promise.all([params, searchParams]);
  const version = typeof query.version === "string" ? query.version : undefined;
  if (query.version !== undefined && (!version || !/^[1-9]\d*$/.test(version)
      || !Number.isSafeInteger(Number(version)))) {
    return { title: "Campaign unavailable | Cosign", robots: { index: false, follow: false } };
  }
  try {
    // Anonymous access guarantees private or closed briefs never enter sharing metadata.
    const detail = await getPublicCampaignDetail(createAnonymousSupabaseClient(), id);
    if (detail) {
      const title = `${detail.title?.trim() || "Campaign"} | Cosign`;
      const description = detail.brief?.replace(/\s+/g, " ").trim().slice(0, 200)
        || `Campaign from ${detail.brand_display_name} on Cosign.`;
      return {
        ...createPublicMetadata(title, description, `/campaigns/${detail.campaign_id}`),
        robots: { index: false, follow: false },
      };
    }
  } catch {
    // An unavailable public read must not reveal a private campaign.
  }
  return { title: "Campaign unavailable | Cosign", robots: { index: false, follow: false } };
}

export default function PublicCampaignDetailRoute(props: PageProps) {
  return <div className={`public-marketing-shell ${styles.site}`}>
    <SiteHeader />
    <CampaignDetailPage {...props} publicRoute />
    <SiteFooter />
  </div>;
}
