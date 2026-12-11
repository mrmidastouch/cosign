import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type CreatorPerformanceVideo = {
  content_id: string;
  content_url: string;
  content_created_at: string;
  view_count: number;
  like_count: number;
  comment_count: number;
  share_count: number;
  retrieved_at: string;
};

export type CreatorPerformanceAccount = {
  connection_id: string;
  provider_display_name: string | null;
  has_video_list_scope: boolean;
  last_success_at: string | null;
  sync_state: "never_synced" | "syncing" | "ready" | "partial" | "unavailable";
  failure_code: string | null;
  videos: CreatorPerformanceVideo[];
};

export type CreatorYouTubePerformanceVideo = {
  video_id: string;
  video_url: string;
  period_start: string;
  period_end: string;
  view_count: number;
  like_count: number;
  comment_count: number;
  share_count: number;
  estimated_minutes_watched: number;
  retrieved_at: string;
};

export type CreatorYouTubePerformanceAccount = {
  connection_id: string;
  display_handle: string | null;
  sync_state: "never_synced" | "syncing" | "ready" | "unavailable";
  failure_code: string | null;
  last_success_at: string | null;
  videos: CreatorYouTubePerformanceVideo[];
};

export type CreatorInstagramPerformanceAccount = {
  connection_id: string;
  display_handle: string | null;
  sync_state: "never_synced" | "syncing" | "ready" | "unavailable";
  failure_code: string | null;
  last_success_at: string | null;
  follower_count: number | null;
  media_count: number | null;
  retrieved_at: string | null;
  verified: boolean | null;
};

type PerformanceRow = {
  connection_id: string;
  platform: string;
  provider_display_name: string | null;
  connection_state: string;
  has_video_list_scope: boolean;
  last_success_at: string | null;
  sync_state: string;
  failure_code: string | null;
  content_id: string | null;
  content_url: string | null;
  content_created_at: string | null;
  reporting_period: string | null;
  period_start_at: string | null;
  period_end_at: string | null;
  view_count: number | null;
  like_count: number | null;
  comment_count: number | null;
  share_count: number | null;
  retrieved_at: string | null;
  verified: boolean | null;
};

type YouTubePerformanceRow = {
  connection_id: string;
  platform: string;
  display_handle: string | null;
  connection_state: string;
  sync_state: string;
  failure_code: string | null;
  last_success_at: string | null;
  video_id: string | null;
  video_url: string | null;
  reporting_period: string | null;
  period_start: string | null;
  period_end: string | null;
  view_count: number | null;
  like_count: number | null;
  comment_count: number | null;
  share_count: number | null;
  estimated_minutes_watched: number | null;
  retrieved_at: string | null;
  verified: boolean | null;
};

type InstagramPerformanceRow = {
  connection_id: string;
  display_handle: string | null;
  connection_state: string;
  sync_state: string;
  failure_code: string | null;
  last_success_at: string | null;
  follower_count: number | null;
  media_count: number | null;
  retrieved_at: string | null;
  verified: boolean | null;
};

type PerformanceDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"],
      "get_my_creator_performance" | "get_my_youtube_performance" | "get_my_instagram_performance"> & {
      get_my_creator_performance: { Args: Record<string, never>; Returns: PerformanceRow[] };
      get_my_youtube_performance: { Args: Record<string, never>; Returns: YouTubePerformanceRow[] };
      get_my_instagram_performance: { Args: Record<string, never>; Returns: InstagramPerformanceRow[] };
    };
  };
};

function performanceClient(client: SupabaseClient<Database>): SupabaseClient<PerformanceDatabase> {
  return client as unknown as SupabaseClient<PerformanceDatabase>;
}

function isCount(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0;
}

function parseRow(value: unknown): PerformanceRow | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const row = value as Record<string, unknown>;
  if (typeof row.connection_id !== "string"
      || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(row.connection_id)
      || row.platform !== "tiktok"
      || typeof row.has_video_list_scope !== "boolean"
      || !["never_synced", "syncing", "ready", "partial", "unavailable"].includes(String(row.sync_state))
      || row.provider_display_name !== null && typeof row.provider_display_name !== "string"
      || row.failure_code !== null && typeof row.failure_code !== "string") return null;
  return row as unknown as PerformanceRow;
}

export async function loadMyCreatorPerformance(
  client: SupabaseClient<Database>,
): Promise<CreatorPerformanceAccount[]> {
  const { data, error } = await performanceClient(client).rpc("get_my_creator_performance");
  if (error) throw new Error("creator_performance_unavailable");
  if (!Array.isArray(data)) throw new Error("creator_performance_unavailable");

  const accounts = new Map<string, CreatorPerformanceAccount>();
  for (const value of data) {
    const row = parseRow(value);
    if (!row) throw new Error("creator_performance_unavailable");
    if (row.connection_state !== "connected" && row.connection_state !== "healthy"
        && row.connection_state !== "permission_limited") continue;
    let account = accounts.get(row.connection_id);
    if (!account) {
      account = {
        connection_id: row.connection_id,
        provider_display_name: row.provider_display_name,
        has_video_list_scope: row.has_video_list_scope,
        last_success_at: row.last_success_at,
        sync_state: row.sync_state as CreatorPerformanceAccount["sync_state"],
        failure_code: row.failure_code,
        videos: [],
      };
      accounts.set(row.connection_id, account);
    }
    if (row.content_id === null && row.content_url === null
        && row.content_created_at === null && row.retrieved_at === null) continue;
    if (row.content_id === null || !/^\d{1,32}$/.test(row.content_id)
        || row.content_url === null || row.content_created_at === null
        || row.reporting_period !== "lifetime_snapshot"
        || row.period_start_at !== row.content_created_at || row.period_end_at !== row.retrieved_at
        || row.retrieved_at === null || row.verified !== true
        || !isCount(row.view_count) || !isCount(row.like_count)
        || !isCount(row.comment_count) || !isCount(row.share_count)) {
      throw new Error("creator_performance_unavailable");
    }
    let parsedURL: URL;
    try {
      parsedURL = new URL(row.content_url);
    } catch {
      throw new Error("creator_performance_unavailable");
    }
    if (parsedURL.protocol !== "https:" || parsedURL.hostname !== "www.tiktok.com"
        || parsedURL.username || parsedURL.password || parsedURL.port) {
      throw new Error("creator_performance_unavailable");
    }
    account.videos.push({
      content_id: row.content_id,
      content_url: parsedURL.href,
      content_created_at: row.content_created_at,
      view_count: row.view_count,
      like_count: row.like_count,
      comment_count: row.comment_count,
      share_count: row.share_count,
      retrieved_at: row.retrieved_at,
    });
  }
  return [...accounts.values()].map((account) => ({
    ...account,
    videos: account.videos.sort((a, b) => b.content_created_at.localeCompare(a.content_created_at)),
  }));
}

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const syncStates = new Set(["never_synced", "syncing", "ready", "unavailable"]);

function isNullableText(value: unknown): value is string | null {
  return value === null || typeof value === "string";
}

function parseYouTubeRow(value: unknown): YouTubePerformanceRow | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const row = value as Record<string, unknown>;
  if (typeof row.connection_id !== "string" || !uuidPattern.test(row.connection_id)
      || row.platform !== "youtube"
      || !["connected", "healthy", "permission_limited"].includes(String(row.connection_state))
      || !syncStates.has(String(row.sync_state))
      || !isNullableText(row.display_handle) || !isNullableText(row.failure_code)
      || !isNullableText(row.last_success_at)) return null;
  return row as unknown as YouTubePerformanceRow;
}

function parseInstagramRow(value: unknown): InstagramPerformanceRow | null {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const row = value as Record<string, unknown>;
  if (typeof row.connection_id !== "string" || !uuidPattern.test(row.connection_id)
      || !["connected", "healthy", "permission_limited"].includes(String(row.connection_state))
      || !syncStates.has(String(row.sync_state))
      || !isNullableText(row.display_handle) || !isNullableText(row.failure_code)
      || !isNullableText(row.last_success_at)) return null;
  return row as unknown as InstagramPerformanceRow;
}

export async function loadMyCreatorYouTubePerformance(
  client: SupabaseClient<Database>,
): Promise<CreatorYouTubePerformanceAccount[]> {
  const { data, error } = await performanceClient(client).rpc("get_my_youtube_performance");
  if (error || !Array.isArray(data)) throw new Error("youtube_performance_unavailable");
  const accounts = new Map<string, CreatorYouTubePerformanceAccount>();
  for (const value of data) {
    const row = parseYouTubeRow(value);
    if (!row) throw new Error("youtube_performance_unavailable");
    let account = accounts.get(row.connection_id);
    if (!account) {
      account = {
        connection_id: row.connection_id,
        display_handle: row.display_handle,
        sync_state: row.sync_state as CreatorYouTubePerformanceAccount["sync_state"],
        failure_code: row.failure_code,
        last_success_at: row.last_success_at,
        videos: [],
      };
      accounts.set(row.connection_id, account);
    }
    const emptySnapshot = row.video_id === null && row.video_url === null
      && row.retrieved_at === null && row.verified === null;
    if (emptySnapshot) continue;
    if (row.reporting_period !== "28d" || typeof row.video_id !== "string"
        || !/^[A-Za-z0-9_-]{11}$/.test(row.video_id)
        || typeof row.video_url !== "string" || typeof row.period_start !== "string"
        || typeof row.period_end !== "string" || typeof row.retrieved_at !== "string"
        || row.verified !== true || !Number.isFinite(Date.parse(row.period_start))
        || !Number.isFinite(Date.parse(row.period_end)) || !Number.isFinite(Date.parse(row.retrieved_at))
        || !isCount(row.view_count) || typeof row.like_count !== "number" || !Number.isSafeInteger(row.like_count) || !isCount(row.comment_count)
        || !isCount(row.share_count) || !isCount(row.estimated_minutes_watched)) {
      throw new Error("youtube_performance_unavailable");
    }
    let videoURL: URL;
    try { videoURL = new URL(row.video_url); }
    catch { throw new Error("youtube_performance_unavailable"); }
    if (videoURL.protocol !== "https:" || videoURL.hostname !== "www.youtube.com"
        || videoURL.username || videoURL.password || videoURL.port
        || videoURL.pathname !== "/watch" || videoURL.search !== `?v=${row.video_id}` || videoURL.hash) {
      throw new Error("youtube_performance_unavailable");
    }
    account.videos.push({
      video_id: row.video_id,
      video_url: videoURL.href,
      period_start: row.period_start,
      period_end: row.period_end,
      view_count: row.view_count,
      like_count: row.like_count,
      comment_count: row.comment_count,
      share_count: row.share_count,
      estimated_minutes_watched: row.estimated_minutes_watched,
      retrieved_at: row.retrieved_at,
    });
  }
  return [...accounts.values()];
}

export async function loadMyCreatorInstagramPerformance(
  client: SupabaseClient<Database>,
): Promise<CreatorInstagramPerformanceAccount[]> {
  const { data, error } = await performanceClient(client).rpc("get_my_instagram_performance");
  if (error || !Array.isArray(data)) throw new Error("instagram_performance_unavailable");
  return data.map((value) => {
    const row = parseInstagramRow(value);
    if (!row) throw new Error("instagram_performance_unavailable");
    const emptySnapshot = row.follower_count === null && row.media_count === null
      && row.retrieved_at === null && row.verified === null;
    if (!emptySnapshot && (!isCount(row.follower_count) || !isCount(row.media_count)
        || typeof row.retrieved_at !== "string" || !Number.isFinite(Date.parse(row.retrieved_at))
        || row.verified !== true)) throw new Error("instagram_performance_unavailable");
    return {
      connection_id: row.connection_id,
      display_handle: row.display_handle,
      sync_state: row.sync_state as CreatorInstagramPerformanceAccount["sync_state"],
      failure_code: row.failure_code,
      last_success_at: row.last_success_at,
      follower_count: row.follower_count,
      media_count: row.media_count,
      retrieved_at: row.retrieved_at,
      verified: row.verified,
    };
  });
}

export async function refreshCreatorPerformance(
  client: SupabaseClient<Database>,
  platform: "youtube" | "instagram",
  connectionID: string,
): Promise<{ count: number }> {
  if (!uuidPattern.test(connectionID)) throw new Error("invalid_connection");
  const functionName = platform === "youtube" ? "youtube-performance" : "instagram-performance";
  const { data, error } = await client.functions.invoke(functionName, {
    body: { action: "refresh", connection_id: connectionID },
  });
  if (error || !data || typeof data !== "object" || Array.isArray(data)
      || data.ok !== true || data.platform !== platform) throw new Error(`${platform}_refresh_failed`);
  if (platform === "youtube") {
    if (data.reporting_period !== "28d" || !Number.isSafeInteger(data.video_count)
        || data.video_count < 0 || data.video_count > 200
        || typeof data.period_start !== "string" || typeof data.period_end !== "string"
        || typeof data.refreshed_at !== "string"
        || !Number.isFinite(Date.parse(data.period_start))
        || !Number.isFinite(Date.parse(data.period_end))
        || !Number.isFinite(Date.parse(data.refreshed_at))) throw new Error("youtube_refresh_invalid");
    return { count: data.video_count };
  }
  if (data.reporting_period !== "current_profile_snapshot" || !isCount(data.follower_count)
      || !isCount(data.media_count) || typeof data.retrieved_at !== "string"
      || !Number.isFinite(Date.parse(data.retrieved_at))) throw new Error("instagram_refresh_invalid");
  return { count: 1 };
}
