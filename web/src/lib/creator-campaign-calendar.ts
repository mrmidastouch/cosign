import { isCampaignPostPlatform, type CampaignPostPlatform } from "./supabase/campaign-post-tracking.ts";
import { compareIsoTimestamps, timestampNanoseconds } from "./iso-timestamp.ts";

export type CreatorCampaignDeadline = {
  deal_id: string;
  campaign_id: string;
  campaign_version: number;
  due_at: string;
  deal_stage: "signed_pre_start" | "in_progress" | "creator_marked_complete" | "brand_dispute";
  title: string | null;
  brand_profile_id: string;
  brand_handle: string;
  brand_display_name: string;
  post_tracking_eligible: boolean;
  linked_post_count: number;
  post_tracking_platform: CampaignPostPlatform | null;
};

export type CreatorCampaignDeadlineCursor = Pick<CreatorCampaignDeadline, "due_at" | "deal_id">;

export type CreatorCampaignDeadlinePage = {
  deadlines: CreatorCampaignDeadline[];
  nextCursor: CreatorCampaignDeadlineCursor | null;
};

const PAGE_SIZE = 30;
const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const activeDeadlineStages = new Set([
  "signed_pre_start",
  "in_progress",
  "creator_marked_complete",
  "brand_dispute",
]);

type DeadlineRpcClient = {
  rpc: (name: "list_my_creator_campaign_deadlines", args: {
    p_before_due_at: string | null;
    p_before_deal_id: string | null;
    p_limit: number;
  }) => PromiseLike<{ data: unknown; error: unknown | null }>;
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function compareDeadlines(
  left: Pick<CreatorCampaignDeadline, "due_at" | "deal_id">,
  right: Pick<CreatorCampaignDeadline, "due_at" | "deal_id">,
): number | null {
  const byTime = compareIsoTimestamps(left.due_at, right.due_at);
  if (byTime !== 0) return byTime;
  const leftID = left.deal_id.toLowerCase();
  const rightID = right.deal_id.toLowerCase();
  return leftID < rightID ? -1 : leftID > rightID ? 1 : 0;
}

/** The calendar is ordered earliest first, so reverse its comparison for the shared refresh helper. */
export function calendarRefreshBoundary(rows: readonly CreatorCampaignDeadline[]) {
  const last = rows.at(-1);
  return last ? {
    cursor: { due_at: last.due_at, deal_id: last.deal_id },
    compare: (left: CreatorCampaignDeadlineCursor, right: CreatorCampaignDeadlineCursor) => {
      const order = compareDeadlines(left, right);
      if (order === null) throw new Error("Invalid calendar cursor timestamp.");
      return -order;
    },
  } : undefined;
}

function parseDeadline(value: unknown): CreatorCampaignDeadline | null {
  if (!isRecord(value)) return null;
  const {
    deal_id, campaign_id, campaign_version, due_at, deal_stage,
    title, brand_profile_id, brand_handle, brand_display_name,
    post_tracking_eligible, linked_post_count, post_tracking_platform,
  } = value;
  const trackingEligible = post_tracking_eligible === undefined ? false : post_tracking_eligible;
  const linkedPostCount = linked_post_count === undefined ? 0 : linked_post_count;
  const trackingPlatform = post_tracking_platform === undefined ? null : post_tracking_platform;
  if (typeof deal_id !== "string" || !uuidPattern.test(deal_id)
      || typeof campaign_id !== "string" || !uuidPattern.test(campaign_id)
      || typeof brand_profile_id !== "string" || !uuidPattern.test(brand_profile_id)
      || !Number.isSafeInteger(campaign_version) || Number(campaign_version) < 1
      || typeof due_at !== "string" || timestampNanoseconds(due_at) === null
      || typeof deal_stage !== "string" || !activeDeadlineStages.has(deal_stage)
      || !(title === null || (typeof title === "string" && title.length <= 200))
      || typeof brand_handle !== "string" || brand_handle.trim() !== brand_handle
      || brand_handle.length < 1 || brand_handle.length > 80
      || typeof brand_display_name !== "string" || brand_display_name.trim() !== brand_display_name
      || brand_display_name.length < 1 || brand_display_name.length > 120
      || typeof trackingEligible !== "boolean"
      || typeof linkedPostCount !== "number" || !Number.isSafeInteger(linkedPostCount) || linkedPostCount < 0
      || !(trackingPlatform === null || isCampaignPostPlatform(trackingPlatform))
      || (trackingEligible && trackingPlatform === null)
      || (!trackingEligible && trackingPlatform !== null)) return null;

  return {
    deal_id: deal_id.toLowerCase(),
    campaign_id: campaign_id.toLowerCase(),
    campaign_version: Number(campaign_version),
    due_at,
    deal_stage: deal_stage as CreatorCampaignDeadline["deal_stage"],
    title,
    brand_profile_id: brand_profile_id.toLowerCase(),
    brand_handle,
    brand_display_name,
    post_tracking_eligible: trackingEligible,
    linked_post_count: Number(linkedPostCount),
    post_tracking_platform: trackingPlatform,
  };
}

export function parseCreatorCampaignDeadlinePage(
  value: unknown,
  before: CreatorCampaignDeadlineCursor | null = null,
  pageSize = PAGE_SIZE,
): CreatorCampaignDeadlinePage | null {
  if (!Array.isArray(value) || !Number.isSafeInteger(pageSize) || pageSize < 1 || pageSize > 49
      || value.length > pageSize + 1) return null;
  if (before && (!uuidPattern.test(before.deal_id)
      || timestampNanoseconds(before.due_at) === null)) return null;
  const parsed = value.map(parseDeadline);
  if (parsed.some((item) => item === null)) return null;
  const deadlines = parsed as CreatorCampaignDeadline[];
  if (new Set(deadlines.map((item) => item.deal_id)).size !== deadlines.length) return null;
  for (let index = 1; index < deadlines.length; index += 1) {
    const order = compareDeadlines(deadlines[index - 1], deadlines[index]);
    if (order === null || order >= 0) return null;
  }
  if (before && deadlines.some((item) => {
    const order = compareDeadlines(before, item);
    return order === null || order >= 0;
  })) return null;

  const hasMore = deadlines.length > pageSize;
  const page = deadlines.slice(0, pageSize);
  return {
    deadlines: page,
    nextCursor: hasMore && page.length > 0
      ? { due_at: page[page.length - 1].due_at, deal_id: page[page.length - 1].deal_id }
      : null,
  };
}

export async function loadMyCreatorCampaignDeadlinePage(
  client: unknown,
  before: CreatorCampaignDeadlineCursor | null = null,
): Promise<CreatorCampaignDeadlinePage> {
  const rpcClient = client as DeadlineRpcClient;
  const { data, error } = await rpcClient.rpc("list_my_creator_campaign_deadlines", {
    p_before_due_at: before?.due_at ?? null,
    p_before_deal_id: before?.deal_id ?? null,
    p_limit: PAGE_SIZE + 1,
  });
  if (error) throw new Error("Creator campaign deadlines are unavailable.");
  const page = parseCreatorCampaignDeadlinePage(data, before);
  if (!page) throw new Error("Creator campaign deadlines returned an invalid page.");
  return page;
}

