import { compareIsoTimestamps } from "./iso-timestamp.ts";
import type { BrandInboxCursor, BrandPrivateInboxRow } from "./supabase/brand-private-inbox";
import type { BrandCampaignCursor } from "./supabase/brand-campaign-summaries";
import type { BrandCampaignRoomLink } from "./supabase/campaign-room";

export function isBrandInboxAccessError(error: unknown): boolean {
  return typeof error === "object" && error !== null && "code" in error
    && typeof error.code === "string"
    && ["42501", "28000", "PGRST301", "PGRST302", "PGRST303", "session_not_found", "refresh_token_not_found", "refresh_token_already_used"].includes(error.code);
}

function comparePosition(leftTime: string, leftId: string, rightTime: string, rightId: string): number {
  const time = compareIsoTimestamps(leftTime, rightTime);
  if (time === null) throw new Error("The inbox cursor timestamp is invalid.");
  if (time !== 0) return time;
  const a = leftId.toLowerCase();
  const b = rightId.toLowerCase();
  return a < b ? -1 : a > b ? 1 : 0;
}

export function oldestInboxPosition(rows: readonly BrandPrivateInboxRow[]) {
  const last = rows.at(-1);
  return last ? {
    cursor: { activityAt: last.activity_at, dealId: last.deal_id },
    compare: (a: BrandInboxCursor, b: BrandInboxCursor) => comparePosition(a.activityAt, a.dealId, b.activityAt, b.dealId),
  } : undefined;
}

export function oldestRoomPosition(rows: readonly BrandCampaignRoomLink[]) {
  const last = rows.at(-1);
  return last ? {
    cursor: { updatedAt: last.updated_at, campaignId: last.campaign_id },
    compare: (a: BrandCampaignCursor, b: BrandCampaignCursor) => comparePosition(a.updatedAt, a.campaignId, b.updatedAt, b.campaignId),
  } : undefined;
}
