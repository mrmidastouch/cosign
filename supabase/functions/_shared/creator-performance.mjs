import { tiktokConnectionInternals as TikTok } from "./tiktok-connection.mjs";
import { isPinnedStagingTarget } from "./account-deletion-worker.mjs";
import { matchesWorkerSecret } from "./notification-delivery.mjs";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const videoListEndpoint = "https://open.tiktokapis.com/v2/video/list/";
const videoFields = [
  "id", "create_time", "share_url", "view_count", "like_count", "comment_count", "share_count",
];
const maximumVideos = 100;

function response(request, config, status, body) {
  const origin = request.headers.get("origin");
  const headers = new Headers({
    "Cache-Control": "private, no-store",
    "Content-Type": "application/json; charset=utf-8",
    "Referrer-Policy": "no-referrer",
    "Vary": "Origin",
    "X-Content-Type-Options": "nosniff",
  });
  if (origin && config.allowedWebOrigins.includes(origin)) {
    headers.set("Access-Control-Allow-Origin", origin);
    headers.set("Access-Control-Allow-Headers", "authorization, apikey, content-type, x-client-info");
    headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
    headers.set("Access-Control-Max-Age", "600");
  }
  return new Response(status === 204 ? null : JSON.stringify(body), { status, headers });
}

async function readBody(request) {
  if (!request.headers.get("content-type")?.toLowerCase().startsWith("application/json")) return null;
  const reader = request.body?.getReader();
  if (!reader) return null;
  const chunks = [];
  let length = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      length += value.byteLength;
      if (length > 8192) {
        await reader.cancel();
        return null;
      }
      chunks.push(value);
    }
  } catch {
    return null;
  } finally {
    reader.releaseLock();
  }
  try {
    const bytes = new Uint8Array(length);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    return JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    return null;
  }
}

function safeCount(value) {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0
    ? value : null;
}

function providerVideo(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)
      || typeof value.id !== "string" || !/^\d{1,32}$/.test(value.id)
      || !Number.isSafeInteger(value.create_time) || value.create_time < 0
      || value.create_time > Math.floor(Date.now() / 1000)) return null;
  let link;
  try {
    link = new URL(value.share_url);
  } catch {
    return null;
  }
  const sharePath = /^\/@[A-Za-z0-9._-]{1,64}\/video\/([0-9]{1,32})\/?$/.exec(link.pathname);
  const viewCount = safeCount(value.view_count);
  const likeCount = safeCount(value.like_count);
  const commentCount = safeCount(value.comment_count);
  const shareCount = safeCount(value.share_count);
  if (link.protocol !== "https:" || link.hostname !== "www.tiktok.com"
      || link.port || link.username || link.password || link.hash
      || sharePath?.[1] !== value.id || viewCount === null || likeCount === null
      || commentCount === null || shareCount === null) return null;
  return {
    content_id: value.id,
    content_url: link.href,
    content_created_at: new Date(value.create_time * 1000).toISOString(),
    view_count: viewCount,
    like_count: likeCount,
    comment_count: commentCount,
    share_count: shareCount,
  };
}

async function fetchCreatorVideos({ accessToken, fetcher }) {
  const videos = new Map();
  let cursor;
  let feedCoverageComplete = false;
  for (let page = 0; page < maximumVideos / 20; page += 1) {
    const url = new URL(videoListEndpoint);
    url.searchParams.set("fields", videoFields.join(","));
    const response = await fetcher(url.href, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ max_count: 20, ...(cursor === undefined ? {} : { cursor }) }),
      redirect: "error",
      signal: AbortSignal.timeout(12_000),
    });
    if (!response.ok && response.status !== 401) throw new Error("provider_request_failed");
    const payload = await response.json().catch(() => null);
    if (response.status === 401) {
      const code = payload?.error?.code ?? payload?.code;
      if (code === "scope_not_authorized") throw new Error("provider_video_scope_revoked");
      if (code === "access_token_invalid") throw new Error("provider_access_token_invalid");
    }
    if (!response.ok) throw new Error("provider_request_failed");
    const error = payload?.error;
    if (!payload || typeof payload !== "object" || Array.isArray(payload)
        || error && error.code !== "ok") {
      throw new Error("provider_response_invalid");
    }
    const data = payload.data;
    const rows = Array.isArray(data?.videos) ? data.videos
      : Array.isArray(data?.video_list) ? data.video_list : null;
    if (!rows || rows.length > 20 || typeof data?.has_more !== "boolean") {
      throw new Error("provider_response_invalid");
    }
    for (const row of rows) {
      const parsed = providerVideo(row);
      if (!parsed) throw new Error("provider_response_invalid");
      videos.set(parsed.content_id, parsed);
      if (videos.size >= maximumVideos) break;
    }
    const hasMore = data.has_more === true;
    if (!hasMore) {
      feedCoverageComplete = true;
      break;
    }
    if (videos.size >= maximumVideos) break;
    if (!Number.isSafeInteger(data.cursor) || data.cursor < 0 || data.cursor === cursor) {
      throw new Error("provider_response_invalid");
    }
    cursor = data.cursor;
  }
  return {
    videos: [...videos.values()],
    feedCoverageComplete,
  };
}

function statusResult(status) {
  const mapping = {
    permission_required: [409, "permission_required"],
    reconnect_required: [409, "reconnect_required"],
    sync_in_progress: [429, "sync_in_progress"],
    rate_limited: [429, "rate_limited"],
    connection_unavailable: [404, "connection_unavailable"],
    campaign_post_tracking_unavailable: [404, "campaign_post_tracking_unavailable"],
  };
  const [httpStatus, error] = mapping[status] ?? [503, "performance_unavailable"];
  return { ok: false, httpStatus, error };
}

function classifyFailure(error) {
  if (error?.message === "provider_video_scope_revoked") return "permission_revoked";
  if (error?.message === "provider_refresh_expired") return "token_expired";
  if (error?.message === "provider_request_failed") return "provider_unavailable";
  return "provider_error";
}

async function renewVideoToken({ config, fetcher, now, ownerID, material, lease, token }) {
  const refreshExpiresAt = Date.parse(material.refresh_expires_at);
  if (!Number.isFinite(refreshExpiresAt) || refreshExpiresAt <= now()) {
    throw new Error("provider_refresh_expired");
  }
  const refreshed = await TikTok.refreshToken({
    config, refresh: token, maximumScopes: material.granted_scopes, fetcher, now,
  });
  if (refreshed.open_id !== material.provider_account_id) {
    throw new Error("provider_identity_mismatch");
  }
  const encrypted = await TikTok.encryptTokenBundle(
    config.encryptionKey, ownerID, material.provider_account_id, refreshed,
  );
  const saved = await TikTok.rpc(config, fetcher, "refresh_tiktok_sync_credentials", {
    ...lease,
    p_encrypted_tokens: encrypted.encrypted_tokens,
    p_nonce: encrypted.nonce,
    p_access_expires_at: refreshed.access_expires_at,
    p_refresh_expires_at: refreshed.refresh_expires_at,
    p_granted_scopes: refreshed.scopes,
  });
  if (saved !== true) throw new Error("tiktok_sync_lease_stale");
  if (!refreshed.scopes.includes("video.list")) {
    throw new Error("tiktok_video_permission_recorded");
  }
  return refreshed;
}

async function refreshCreatorConnection({ config, fetcher, now, ownerID, connectionID, dealID, recordDailyEvidence = false }) {
  const identity = { p_creator_user_id: ownerID, p_connection_id: connectionID };
  let material;
  try {
    material = await TikTok.rpc(config, fetcher, "begin_tiktok_sync_lease", {
      ...identity,
      p_deal_id: dealID ?? null,
    });
  } catch {
    return { ok: false, httpStatus: 503, error: "performance_unavailable" };
  }
  if (!material || material.status !== "ready") return statusResult(material?.status);
  if (material.connection_id !== connectionID.toLowerCase() || !uuidPattern.test(material.sync_id ?? "")) {
    return statusResult();
  }
  const lease = { ...identity, p_sync_id: material.sync_id };
  const staleStatus = dealID ? "campaign_post_tracking_unavailable" : "connection_unavailable";

  try {
    let token = await TikTok.decryptTokenBundle(
      config.encryptionKey,
      ownerID,
      material.provider_account_id,
      material.encrypted_tokens,
      material.nonce,
    );
    const expiresAt = Date.parse(material.access_expires_at);
    if (!Number.isFinite(expiresAt) || token.open_id !== material.provider_account_id
        || !Array.isArray(material.granted_scopes) || !material.granted_scopes.includes("video.list")
        || !token.scopes.includes("video.list") || token.scopes.some((scope) => !material.granted_scopes.includes(scope))) {
      throw new Error("invalid_encrypted_tokens");
    }

    const renewal = { config, fetcher, now, ownerID, material, lease };
    const needsRenewal = expiresAt <= now() + 60_000;
    if (needsRenewal) token = await renewVideoToken({ ...renewal, token });
    let feed;
    try {
      feed = await fetchCreatorVideos({ accessToken: token.access_token, fetcher });
    } catch (error) {
      if (needsRenewal || error?.message !== "provider_access_token_invalid") throw error;
      token = await renewVideoToken({ ...renewal, token });
      feed = await fetchCreatorVideos({ accessToken: token.access_token, fetcher });
    }
    const { videos, feedCoverageComplete } = feed;
    const savedCount = await TikTok.rpc(config, fetcher, "finish_tiktok_sync", {
      ...lease,
      p_provider_account_id: material.provider_account_id,
      p_granted_scopes: token.scopes,
      p_videos: videos,
      p_feed_coverage_complete: feedCoverageComplete,
      p_record_daily_evidence: recordDailyEvidence,
    });
    if (!Number.isSafeInteger(savedCount) || savedCount !== videos.length) {
      throw new Error("snapshot_store_failed");
    }
    return {
      ok: true,
      platform: "tiktok",
      video_count: savedCount,
      feed_coverage_complete: feedCoverageComplete,
      reporting_period: "lifetime_snapshot",
      refreshed_at: new Date(now()).toISOString(),
    };
  } catch (error) {
    if (error?.message === "tiktok_sync_lease_stale") return statusResult(staleStatus);
    if (error?.message === "tiktok_video_permission_recorded") return statusResult("permission_required");
    const failureCode = classifyFailure(error);
    const recorded = await TikTok.rpc(config, fetcher, "fail_tiktok_sync", {
      ...lease,
      p_failure_code: failureCode,
    }).catch(() => null);
    if (recorded === false) return statusResult(staleStatus);
    if (recorded === null) return statusResult();
    if (failureCode === "permission_revoked") {
      return statusResult("permission_required");
    }
    if (failureCode === "token_expired") {
      return statusResult("reconnect_required");
    }
    return { ok: false, httpStatus: 502, error: "performance_refresh_failed" };
  }
}

async function scheduledRefresh(request, { env, config, fetcher, now }) {
  if (request.headers.has("origin")) {
    return response(request, config, 403, { error: "origin_not_allowed" });
  }
  const authorization = request.headers.get("authorization") ?? "";
  const suppliedSecret = /^Bearer\s+(.+)$/i.exec(authorization)?.[1] ?? "";
  const expectedSecret = typeof env.COSIGN_TIKTOK_SCHEDULED_SYNC_SECRET === "string"
    ? env.COSIGN_TIKTOK_SCHEDULED_SYNC_SECRET : "";
  if (!await matchesWorkerSecret(suppliedSecret, expectedSecret)) {
    return response(request, config, 401, { error: "unauthorized" });
  }
  if (env.COSIGN_TIKTOK_SCHEDULED_SYNC_ENABLED !== "true"
      || !isPinnedStagingTarget(env.COSIGN_BACKEND_ENV, config.supabaseURL)
      || !config.performanceConfigured) {
    return response(request, config, 503, { error: "scheduled_sync_not_configured" });
  }

  let claims;
  try {
    claims = await TikTok.rpc(config, fetcher, "claim_due_tiktok_performance_syncs", {
      p_limit: 1,
      p_lease_seconds: 300,
    });
  } catch {
    return response(request, config, 503, { error: "scheduled_sync_unavailable" });
  }
  if (!Array.isArray(claims) || claims.length > 1) {
    return response(request, config, 503, { error: "scheduled_sync_unavailable" });
  }
  let processed = 0;
  for (const claim of claims) {
    if (!claim || !uuidPattern.test(claim.creator_user_id ?? "")
        || !uuidPattern.test(claim.connection_id ?? "")
        || !uuidPattern.test(claim.lease_token ?? "")) {
      return response(request, config, 503, { error: "scheduled_sync_unavailable" });
    }
    const result = await refreshCreatorConnection({
      config,
      fetcher,
      now,
      ownerID: claim.creator_user_id,
      connectionID: claim.connection_id,
    });
    try {
      await TikTok.rpc(config, fetcher, "finish_tiktok_performance_scheduled_sync", {
        p_creator_user_id: claim.creator_user_id,
        p_connection_id: claim.connection_id,
        p_lease_token: claim.lease_token,
        p_outcome: result.ok ? "success" : "failure",
      });
    } catch {
      return response(request, config, 503, { error: "scheduled_sync_unavailable" });
    }
    processed += 1;
  }
  return response(request, config, 200, { ok: true, processed });
}

export function createCreatorPerformanceHandler({ env, fetcher = fetch, now = () => Date.now() }) {
  const config = TikTok.tiktokConfiguration(env);
  return async function handle(request) {
    const origin = request.headers.get("origin");
    if (request.method === "OPTIONS") {
      if (!origin || !config.allowedWebOrigins.includes(origin)) {
        return response(request, config, 403, { error: "origin_not_allowed" });
      }
      return response(request, config, 204, {});
    }
    if (request.method !== "POST") return response(request, config, 405, { error: "method_not_allowed" });
    if (origin && !config.allowedWebOrigins.includes(origin)) {
      return response(request, config, 403, { error: "origin_not_allowed" });
    }
    const body = await readBody(request);
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return response(request, config, 400, { error: "invalid_request" });
    }
    if (body.action === "scheduled_refresh" && Object.keys(body).length === 1) {
      return await scheduledRefresh(request, { env, config, fetcher, now });
    }
    if (!config.baseConfigured || !config.performanceConfigured) {
      return response(request, config, 503, { error: "provider_not_configured" });
    }
    const campaignRefresh = body.action === "refresh_campaign_posts";
    const validAction = campaignRefresh
      ? Object.keys(body).length === 3 && typeof body.deal_id === "string" && uuidPattern.test(body.deal_id)
      : body.action === "refresh" && Object.keys(body).length === 2;
    if (!validAction || typeof body.connection_id !== "string" || !uuidPattern.test(body.connection_id)) {
      return response(request, config, 400, { error: "invalid_request" });
    }
    const ownerID = await TikTok.authenticatedUser(request, config, fetcher);
    if (!ownerID) return response(request, config, 401, { error: "auth_required" });

    const result = await refreshCreatorConnection({
      config,
      fetcher,
      now,
      ownerID,
      connectionID: body.connection_id,
      dealID: campaignRefresh ? body.deal_id : undefined,
      recordDailyEvidence: !campaignRefresh && env.COSIGN_DAILY_QUEST_METRIC_EVIDENCE_ENABLED === "true",
    });
    if (!result.ok) {
      return response(request, config, result.httpStatus, { error: result.error });
    }
    return response(request, config, 200, campaignRefresh ? {
      ...result, deal_id: body.deal_id, connection_id: body.connection_id,
    } : result);
  };
}

export const creatorPerformanceInternals = { providerVideo, fetchCreatorVideos };
