import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export const campaignPostPlatformNames = {
  tiktok: "TikTok",
  instagram: "Instagram",
  youtube: "YouTube",
} as const;

export type CampaignPostPlatform = keyof typeof campaignPostPlatformNames;

export function isCampaignPostPlatform(value: unknown): value is CampaignPostPlatform {
  return typeof value === "string" && Object.hasOwn(campaignPostPlatformNames, value);
}

export type CreatorCampaignPostCandidate = {
  deal_id: string;
  connection_id: string;
  account_display_name: string;
  connection_state: string;
  has_video_list_scope: boolean;
  sync_state: string;
  last_success_at: string | null;
  provider_content_id: string | null;
  provider_content_url: string | null;
  provider_content_title: string | null;
  published_at: string | null;
  linked_at: string | null;
  is_late: boolean;
  is_in_latest_sync: boolean;
};

export type BrandCampaignPostLink = {
  deal_id: string;
  tracking_eligible: boolean;
  provider_content_id: string | null;
  provider_content_url: string | null;
  published_at: string | null;
  linked_at: string | null;
  is_late: boolean;
  platform: CampaignPostPlatform;
};

export type CreatorCampaignPostLinkReceipt = {
  deal_id: string;
  connection_id: string;
  provider_content_id: string;
  provider_content_url: string;
  published_at: string;
  linked_at: string;
  is_late: boolean;
};
export type CampaignPostLinkInput = {
  dealID: string;
  connectionID: string;
  contentID: string;
  requestID: string;
  platform: CampaignPostPlatform;
};

type RpcResult = { data: unknown; error: unknown | null };
type RpcClient = {
  rpc: (name: string, args: Record<string, unknown>) => PromiseLike<RpcResult>;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const numericPostID = /^\d{1,32}$/;
const youtubeVideoID = /^[A-Za-z0-9_-]{11}$/;
const syncStates = new Set(["never_synced", "syncing", "ready", "partial", "unavailable"]);
const connectionStates = new Set(["connected", "healthy", "permission_limited", "disconnected", "revoked"]);
const campaignPostRoutes = {
  tiktok: {
    candidates: "list_my_creator_campaign_post_candidates",
    link: "link_my_creator_campaign_post",
    brandLinks: "list_brand_deal_creator_post_links",
    feed: "creator-performance",
    host: "www.tiktok.com",
  },
  instagram: {
    candidates: "list_my_creator_instagram_campaign_post_candidates",
    link: "link_my_creator_instagram_campaign_post",
    brandLinks: "list_brand_deal_creator_instagram_post_links",
    feed: "instagram-post-sync",
    host: "www.instagram.com",
  },
  youtube: {
    candidates: "list_my_creator_youtube_campaign_post_candidates",
    link: "link_my_creator_youtube_campaign_post",
    brandLinks: "list_brand_deal_creator_youtube_post_links",
    feed: "youtube-campaign-post-sync",
    host: "www.youtube.com",
  },
} as const;

function record(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function validContentID(value: unknown, platform: CampaignPostPlatform): value is string {
  return typeof value === "string" && (platform === "youtube" ? youtubeVideoID : numericPostID).test(value);
}

export function validCampaignPostLink(input: CampaignPostLinkInput): boolean {
  return isCampaignPostPlatform(input.platform) && uuid.test(input.dealID)
    && uuid.test(input.connectionID) && uuid.test(input.requestID)
    && validContentID(input.contentID, input.platform);
}

function safePostURL(value: unknown, platform: CampaignPostPlatform, postID: unknown): value is string {
  if (typeof value !== "string") return false;
  try {
    const url = new URL(value);
    return url.protocol === "https:" && url.hostname === campaignPostRoutes[platform].host
      && !url.username && !url.password && !url.port
      && (platform !== "youtube" || (url.pathname === "/watch" && url.search === `?v=${postID}` && !url.hash));
  } catch { return false; }
}

function validDate(value: unknown): value is string {
  return typeof value === "string" && Number.isFinite(Date.parse(value));
}

function parseCandidate(value: unknown, dealID: string, platform: CampaignPostPlatform): CreatorCampaignPostCandidate | null {
  if (!record(value)) return null;
  const row = value;
  const title = row.provider_content_title ?? null;
  if (typeof row.deal_id !== "string" || row.deal_id.toLowerCase() !== dealID
      || typeof row.connection_id !== "string" || !uuid.test(row.connection_id)
      || typeof row.account_display_name !== "string" || !row.account_display_name.trim()
      || row.account_display_name.length > 120
      || typeof row.connection_state !== "string" || !connectionStates.has(row.connection_state)
      || typeof row.has_video_list_scope !== "boolean"
      || typeof row.sync_state !== "string" || !syncStates.has(row.sync_state)
      || !(row.last_success_at === null || validDate(row.last_success_at))
      || !(row.provider_content_id === null || validContentID(row.provider_content_id, platform))
      || !(row.provider_content_url === null || safePostURL(row.provider_content_url, platform, row.provider_content_id))
      || (platform === "youtube" && row.provider !== platform)
      || !(title === null || (typeof title === "string" && Array.from(title).length <= 200))
      || !(row.published_at === null || validDate(row.published_at))
      || !(row.linked_at === null || validDate(row.linked_at))
      || typeof row.is_late !== "boolean" || typeof row.is_in_latest_sync !== "boolean") return null;
  const hasContent = row.provider_content_id !== null;
  if (hasContent !== (row.provider_content_url !== null)
      || hasContent !== (row.published_at !== null)
      || (row.linked_at !== null && !hasContent)) return null;
  return {
    deal_id: dealID,
    connection_id: row.connection_id.toLowerCase(),
    account_display_name: row.account_display_name,
    connection_state: row.connection_state,
    has_video_list_scope: row.has_video_list_scope,
    sync_state: row.sync_state,
    last_success_at: row.last_success_at as string | null,
    provider_content_id: row.provider_content_id as string | null,
    provider_content_url: row.provider_content_url as string | null,
    provider_content_title: title,
    published_at: row.published_at as string | null,
    linked_at: row.linked_at as string | null,
    is_late: row.is_late,
    is_in_latest_sync: row.is_in_latest_sync,
  };
}

function parseBrandLink(value: unknown, dealID: string, platform: CampaignPostPlatform): BrandCampaignPostLink | null {
  if (!record(value) || typeof value.deal_id !== "string"
      || value.deal_id.toLowerCase() !== dealID || typeof value.tracking_eligible !== "boolean"
      || (platform === "youtube" && value.provider !== platform)
      || typeof value.is_late !== "boolean") return null;
  const empty = value.provider_content_id === null && value.provider_content_url === null
    && value.published_at === null && value.linked_at === null;
  if (!empty && (!validContentID(value.provider_content_id, platform)
      || !safePostURL(value.provider_content_url, platform, value.provider_content_id) || !validDate(value.published_at)
      || !validDate(value.linked_at))) return null;
  return {
    deal_id: dealID,
    tracking_eligible: value.tracking_eligible,
    provider_content_id: value.provider_content_id as string | null,
    provider_content_url: value.provider_content_url as string | null,
    published_at: value.published_at as string | null,
    linked_at: value.linked_at as string | null,
    is_late: value.is_late,
    platform,
  };
}

function rpcClient(client: SupabaseClient<Database>): RpcClient {
  return client as unknown as RpcClient;
}

export async function listMyCreatorCampaignPosts(
  client: SupabaseClient<Database>, dealID: string, platform: CampaignPostPlatform,
): Promise<CreatorCampaignPostCandidate[]> {
  const normalizedDealID = dealID.toLowerCase();
  if (!uuid.test(normalizedDealID)) throw new Error("campaign_post_unavailable");
  const { data, error } = await rpcClient(client).rpc(campaignPostRoutes[platform].candidates, {
    p_deal_id: normalizedDealID,
  });
  if (error || !Array.isArray(data) || data.length > 250) throw new Error("campaign_post_unavailable");
  const rows = data.map((row) => parseCandidate(row, normalizedDealID, platform));
  if (rows.some((row) => row === null)) throw new Error("campaign_post_unavailable");
  const candidates = rows as CreatorCampaignPostCandidate[];
  if (new Set(candidates.map((row) => `${row.connection_id}:${row.provider_content_id ?? "empty"}`)).size !== candidates.length) {
    throw new Error("campaign_post_unavailable");
  }
  return candidates;
}

export async function linkMyCreatorCampaignPost(
  client: SupabaseClient<Database>, input: CampaignPostLinkInput,
): Promise<CreatorCampaignPostLinkReceipt> {
  const { dealID, connectionID, contentID: providerContentID, requestID, platform } = input;
  if (!validCampaignPostLink(input)) throw new Error("invalid_campaign_post_request");
  const idArgument = platform === "youtube" ? "p_video_id" : "p_provider_content_id";
  const { data, error } = await rpcClient(client).rpc(campaignPostRoutes[platform].link, {
    p_deal_id: dealID.toLowerCase(), p_connection_id: connectionID.toLowerCase(),
    [idArgument]: providerContentID, p_request_id: requestID.toLowerCase(),
  });
  if (error) throw new Error("campaign_post_link_unconfirmed");
  return parseLinkReceipt(data, input);
}

function parseLinkReceipt(
  data: unknown, { dealID, connectionID, contentID: providerContentID, platform }: CampaignPostLinkInput,
  requireProvider = platform === "youtube",
): CreatorCampaignPostLinkReceipt {
  if (!Array.isArray(data) || data.length !== 1 || !record(data[0])) throw new Error("campaign_post_link_unconfirmed");
  const row = data[0];
  if (typeof row.deal_id !== "string" || row.deal_id.toLowerCase() !== dealID.toLowerCase()
      || typeof row.connection_id !== "string" || row.connection_id.toLowerCase() !== connectionID.toLowerCase()
      || typeof row.provider_content_id !== "string" || row.provider_content_id !== providerContentID
      || (requireProvider && row.provider !== platform)
      || !safePostURL(row.provider_content_url, platform, providerContentID) || !validDate(row.published_at)
      || !validDate(row.linked_at) || typeof row.is_late !== "boolean") {
    throw new Error("campaign_post_link_unconfirmed");
  }
  return {
    deal_id: dealID.toLowerCase(), connection_id: connectionID.toLowerCase(),
    provider_content_id: providerContentID, provider_content_url: row.provider_content_url,
    published_at: row.published_at, linked_at: row.linked_at, is_late: row.is_late,
  };
}

export async function readCreatorCampaignPostLinkReceipt(
  client: SupabaseClient<Database>, input: CampaignPostLinkInput,
): Promise<CreatorCampaignPostLinkReceipt | null | "unsupported"> {
  if (!validCampaignPostLink(input)) throw new Error("invalid_campaign_post_request");
  const { data, error } = await rpcClient(client).rpc("get_my_creator_campaign_post_link_receipt", {
    p_deal_id: input.dealID.toLowerCase(), p_connection_id: input.connectionID.toLowerCase(),
    p_provider_content_id: input.contentID, p_request_id: input.requestID.toLowerCase(),
    p_provider: input.platform,
  });
  if (record(error) && error.code === "PGRST202") return "unsupported";
  if (error) throw error;
  if (Array.isArray(data) && data.length === 0) return null;
  return parseLinkReceipt(data, input, true);
}

export async function refreshMyCampaignPostFeed(
  client: SupabaseClient<Database>, platform: CampaignPostPlatform, connectionID: string, dealID: string,
): Promise<number> {
  if (!uuid.test(connectionID) || !uuid.test(dealID)) throw new Error("campaign_post_refresh_unavailable");
  const { data, error } = await client.functions.invoke(campaignPostRoutes[platform].feed, {
    body: {
      action: "refresh", connection_id: connectionID.toLowerCase(),
      ...(platform === "tiktok" ? {} : { deal_id: dealID.toLowerCase() }),
    },
  });
  if (error || !record(data) || data.ok !== true || data.platform !== platform) {
    throw new Error("campaign_post_refresh_unavailable");
  }
  const count = platform === "tiktok" ? data.video_count : data.post_count;
  if (typeof count !== "number" || !Number.isSafeInteger(count) || count < 0 || count > 200
      || !validDate(data.refreshed_at)
      || (platform !== "tiktok" && !["ready", "partial"].includes(String(data.coverage)))
      || (platform === "tiktok" && (data.reporting_period !== "lifetime_snapshot"
        || typeof data.feed_coverage_complete !== "boolean"))) {
    throw new Error("campaign_post_refresh_unavailable");
  }
  return count;
}

export async function listBrandCampaignPostLinks(
  client: SupabaseClient<Database>, dealID: string,
): Promise<BrandCampaignPostLink[]> {
  const normalizedDealID = dealID.toLowerCase();
  if (!uuid.test(normalizedDealID)) throw new Error("campaign_post_unavailable");
  const groups = await Promise.all((["tiktok", "instagram", "youtube"] as const).map(async (platform) => {
    const { data, error } = await rpcClient(client).rpc(campaignPostRoutes[platform].brandLinks, {
      p_deal_id: normalizedDealID,
    });
    // Older environments can still read TikTok and Instagram links.
    if (platform === "youtube" && record(error) && error.code === "PGRST202") return [];
    if (error) throw Object.assign(new Error("campaign_post_unavailable"), {
      code: record(error) ? error.code : undefined,
    });
    if (!Array.isArray(data) || data.length > 250) throw new Error("campaign_post_unavailable");
    const parsed = data.map((row) => parseBrandLink(row, normalizedDealID, platform));
    if (parsed.some((row) => row === null)) throw new Error("campaign_post_unavailable");
    return parsed as BrandCampaignPostLink[];
  }));
  const rows = groups.flat();
  const unique = new Set(rows.filter((row) => row.provider_content_id !== null)
    .map((row) => `${row.platform}:${row.provider_content_id}`));
  if (unique.size !== rows.filter((row) => row.provider_content_id !== null).length) {
    throw new Error("campaign_post_unavailable");
  }
  return rows.filter((row) => row.tracking_eligible && row.provider_content_id !== null);
}

export async function readBrandCampaignPostNoticeTarget(
  client: SupabaseClient<Database>, dealId: string, noticeId: string,
) {
  if (!uuid.test(dealId) || !uuid.test(noticeId)) throw new Error("campaign_post_unavailable");
  const { data, error } = await rpcClient(client).rpc("get_my_brand_campaign_post_notice_target", {
    p_deal_id: dealId, p_notification_id: noticeId,
  });
  if (error) throw error;
  if (Array.isArray(data) && data.length === 0) return null;
  const row = Array.isArray(data) && data.length === 1 ? data[0] : null;
  if (!record(row) || !isCampaignPostPlatform(row.platform) || !validContentID(row.provider_content_id, row.platform)) {
    throw new Error("campaign_post_unavailable");
  }
  return `${row.platform}:${row.provider_content_id}`;
}
