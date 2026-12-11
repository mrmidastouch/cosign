import { compareIsoTimestamps } from "./iso-timestamp.ts";
import { refreshLoadedPages } from "./refresh-loaded-pages.ts";
import type { BrandCampaignCursor, BrandCampaignSummary } from "./supabase/brand-campaign-summaries";

function compareCampaignCursors(left: BrandCampaignCursor, right: BrandCampaignCursor): number {
  const time = compareIsoTimestamps(left.updatedAt, right.updatedAt);
  if (time === null) throw new Error("The campaign update timestamp is invalid.");
  if (time !== 0) return time;
  const a = left.campaignId.toLowerCase();
  const b = right.campaignId.toLowerCase();
  return a < b ? -1 : a > b ? 1 : 0;
}

export function oldestBrandCampaign(rows: readonly BrandCampaignSummary[]): BrandCampaignCursor | null {
  const last = rows.at(-1);
  return last ? { updatedAt: last.updated_at, campaignId: last.campaign_id } : null;
}

export function refreshBrandCampaignPages(
  through: BrandCampaignCursor | null,
  read: (before: BrandCampaignCursor | null) => Promise<{ items: BrandCampaignSummary[]; nextCursor: BrandCampaignCursor | null }>,
  isCurrent: () => boolean,
) {
  return refreshLoadedPages(1, read, (row) => row.campaign_id.toLowerCase(), isCurrent,
    through ? { cursor: through, compare: compareCampaignCursors } : undefined);
}
