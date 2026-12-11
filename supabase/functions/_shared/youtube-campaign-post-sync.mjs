import { youtubeConnectionInternals } from "./youtube-connection.mjs";

const tokenEndpoint = "https://oauth2.googleapis.com/token";
const channelsEndpoint = "https://www.googleapis.com/youtube/v3/channels";
const playlistItemsEndpoint = "https://www.googleapis.com/youtube/v3/playlistItems";
const videosEndpoint = "https://www.googleapis.com/youtube/v3/videos";
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const channelIDPattern = /^[A-Za-z0-9_-]{1,64}$/;
const videoIDPattern = /^[A-Za-z0-9_-]{11}$/;
const maximumItems = 200;
const pageSize = 50;
const dataScope = "https://www.googleapis.com/auth/youtube.readonly";

function response(request, config, status, body) {
  const headers = new Headers({
    "Cache-Control": "private, no-store",
    "Content-Type": "application/json; charset=utf-8",
    "Referrer-Policy": "no-referrer",
    "Vary": "Origin",
    "X-Content-Type-Options": "nosniff",
  });
  const origin = request.headers.get("origin");
  if (origin && config.allowedWebOrigins.includes(origin)) {
    headers.set("Access-Control-Allow-Origin", origin);
    headers.set("Access-Control-Allow-Headers", "authorization, apikey, content-type, x-client-info");
    headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
  }
  return new Response(status === 204 ? null : JSON.stringify(body), { status, headers });
}

async function readBody(request) {
  const reader = request.body?.getReader();
  if (!reader) return null;
  const chunks = [];
  let length = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      length += value.byteLength;
      if (length > 2048) return null;
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  try {
    const bytes = new Uint8Array(length);
    let offset = 0;
    for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
    const value = JSON.parse(new TextDecoder().decode(bytes));
    if (!value || typeof value !== "object" || Array.isArray(value)
        || typeof value.connection_id !== "string" || !uuidPattern.test(value.connection_id)) return null;
    if (value.action === "refresh" && Object.keys(value).length === 3
        && typeof value.deal_id === "string" && uuidPattern.test(value.deal_id)) return value;
    if (value.action === "refresh_daily_posts" && Object.keys(value).length === 2) return value;
    return null;
  } catch {
    return null;
  }
}

async function authenticatedUser(request, config, fetcher) {
  const authorization = request.headers.get("authorization");
  if (!authorization || !/^Bearer\s+\S+$/i.test(authorization)) return null;
  try {
    const result = await fetcher(`${config.supabaseURL}/auth/v1/user`, {
      headers: { apikey: config.publicKey, Authorization: authorization },
      redirect: "error",
      signal: AbortSignal.timeout(10_000),
    });
    if (!result.ok) return null;
    const payload = await result.json().catch(() => null);
    return typeof payload?.id === "string" && uuidPattern.test(payload.id) ? payload.id : null;
  } catch {
    return null;
  }
}

async function rpc(config, fetcher, name, parameters) {
  const result = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: config.serviceRoleKey,
      Authorization: `Bearer ${config.serviceRoleKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(parameters),
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  const payload = await result.json().catch(() => null);
  if (!result.ok) {
    const error = new Error("database_request_failed");
    error.code = payload?.code;
    error.rpcMessage = payload?.message;
    throw error;
  }
  return payload;
}

async function refreshToken({ config, fetcher, bundle, now }) {
  const result = await fetcher(tokenEndpoint, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: config.clientID,
      client_secret: config.clientSecret,
      refresh_token: bundle.refresh_token,
      grant_type: "refresh_token",
    }),
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  const payload = await result.json().catch(() => null);
  if (!result.ok || !payload || typeof payload.access_token !== "string"
      || payload.token_type?.toLowerCase() !== "bearer"
      || !Number.isSafeInteger(payload.expires_in) || payload.expires_in < 60
      || payload.expires_in > 86_400) {
    if (result.status === 400 && payload?.error === "invalid_grant") throw new Error("token_expired");
    throw new Error("provider_error");
  }
  let grantedScopes = bundle.granted_scopes;
  if (Object.hasOwn(payload, "scope")) {
    if (typeof payload.scope !== "string") throw new Error("provider_error");
    grantedScopes = [...new Set(payload.scope.split(/\s+/).filter(Boolean))].sort();
    if (!grantedScopes.includes(dataScope)) throw new Error("token_expired");
    if (grantedScopes.some((scope) => !youtubeConnectionInternals.requiredScopes.includes(scope)
        || !bundle.granted_scopes.includes(scope))) {
      throw new Error("provider_error");
    }
  }
  return {
    bundle: {
      access_token: payload.access_token,
      refresh_token: typeof payload.refresh_token === "string" ? payload.refresh_token : bundle.refresh_token,
      granted_scopes: grantedScopes,
    },
    accessExpiresAt: new Date(now() + payload.expires_in * 1000).toISOString(),
  };
}

async function providerJSON(fetcher, url, accessToken) {
  const result = await fetcher(url, {
    headers: { Authorization: `Bearer ${accessToken}` },
    redirect: "error",
    signal: AbortSignal.timeout(15_000),
  });
  const payload = await result.json().catch(() => null);
  if (!result.ok || !payload || typeof payload !== "object" || Array.isArray(payload)) {
    const reasons = payload?.error?.errors;
    const details = payload?.error?.details;
    const insufficientScope = (Array.isArray(reasons) && reasons.some((error) => error?.reason === "insufficientPermissions"))
      || (Array.isArray(details) && details.some((detail) => detail?.reason === "ACCESS_TOKEN_SCOPE_INSUFFICIENT"));
    if (result.status === 401) throw new Error("token_expired");
    if (result.status === 403 && insufficientScope) throw new Error("permission_revoked");
    throw new Error("provider_error");
  }
  return payload;
}

async function uploadsPlaylist(fetcher, accessToken, channelID) {
  const url = new URL(channelsEndpoint);
  url.searchParams.set("part", "contentDetails");
  url.searchParams.set("id", channelID);
  const payload = await providerJSON(fetcher, url.href, accessToken);
  if (payload.error) throw new Error("provider_error");
  const channel = Array.isArray(payload.items) ? payload.items[0] : null;
  if (!channel || channel.id !== channelID) throw new Error("permission_revoked");
  const playlistID = channel.contentDetails?.relatedPlaylists?.uploads;
  if (typeof playlistID !== "string" || !channelIDPattern.test(playlistID)) {
    throw new Error("provider_error");
  }
  return playlistID;
}

async function listUploadIDs(fetcher, accessToken, playlistID) {
  const videoIDs = [];
  const seen = new Set();
  let pageToken = null;
  let hasMore = false;
  do {
    const url = new URL(playlistItemsEndpoint);
    url.searchParams.set("part", "contentDetails");
    url.searchParams.set("playlistId", playlistID);
    url.searchParams.set("maxResults", String(pageSize));
    if (pageToken) url.searchParams.set("pageToken", pageToken);
    const payload = await providerJSON(fetcher, url.href, accessToken);
    if (payload.error || !Array.isArray(payload.items) || payload.items.length > pageSize) {
      throw new Error("provider_error");
    }
    for (const item of payload.items) {
      const videoID = item?.contentDetails?.videoId;
      // Deleted playlist entries may remain in an uploads playlist without a
      // usable video ID. Ignore those entries instead of failing the Creator's
      // entire feed; malformed IDs that do exist still fail closed.
      if (typeof videoID !== "string" || !videoIDPattern.test(videoID)) continue;
      if (seen.has(videoID)) throw new Error("provider_error");
      seen.add(videoID);
      videoIDs.push(videoID);
      if (videoIDs.length === maximumItems) break;
    }
    hasMore = typeof payload.nextPageToken === "string" && payload.nextPageToken.length > 0;
    if (hasMore && (payload.nextPageToken === pageToken || payload.items.length === 0)) {
      throw new Error("provider_error");
    }
    pageToken = hasMore ? payload.nextPageToken : null;
  } while (videoIDs.length < maximumItems && hasMore);
  return { videoIDs, coverage: hasMore ? "partial" : "ready" };
}

function parsePublicVideos(payload, requestedIDs, channelID, now) {
  if (!payload || payload.error || !Array.isArray(payload.items) || payload.items.length > requestedIDs.length) {
    throw new Error("provider_error");
  }
  const requested = new Set(requestedIDs);
  const seen = new Set();
  const rows = [];
  for (const video of payload.items) {
    const id = video?.id;
    const snippet = video?.snippet;
    const privacyStatus = video?.status?.privacyStatus;
    const published = typeof snippet?.publishedAt === "string" ? Date.parse(snippet.publishedAt) : NaN;
    if (typeof id !== "string" || !videoIDPattern.test(id) || !requested.has(id) || seen.has(id)
        || snippet?.channelId !== channelID || !Number.isFinite(published) || published > now()
        || !["public", "private", "unlisted"].includes(privacyStatus)) {
      throw new Error("provider_error");
    }
    seen.add(id);
    if (privacyStatus !== "public") continue;
    const title = typeof snippet.title === "string"
      ? Array.from(snippet.title.normalize("NFC").trim()).slice(0, 200).join("") : "";
    if (!title) throw new Error("provider_error");
    rows.push({ video_id: id, title, published_at: new Date(published).toISOString() });
  }
  return rows;
}

async function fetchPublicUploads(fetcher, accessToken, channelID, now) {
  const playlistID = await uploadsPlaylist(fetcher, accessToken, channelID);
  const { videoIDs, coverage } = await listUploadIDs(fetcher, accessToken, playlistID);
  const batches = [];
  for (let index = 0; index < videoIDs.length; index += pageSize) {
    batches.push(videoIDs.slice(index, index + pageSize));
  }
  const rowsByBatch = await Promise.all(batches.map(async (batch) => {
    const url = new URL(videosEndpoint);
    url.searchParams.set("part", "snippet,status");
    url.searchParams.set("id", batch.join(","));
    const payload = await providerJSON(fetcher, url.href, accessToken);
    return parsePublicVideos(payload, batch, channelID, now);
  }));
  return { rows: rowsByBatch.flat(), coverage };
}

function failureCode(error) {
  return error instanceof Error && ["permission_revoked", "token_expired"].includes(error.message)
    ? error.message : "provider_error";
}

function staleLease(error) {
  return error?.rpcMessage === "youtube_sync_lease_stale" || error?.code === "youtube_sync_lease_stale";
}

export function createYouTubeCampaignPostSyncHandler({ env, fetcher = fetch, now = () => Date.now() }) {
  const config = youtubeConnectionInternals.configuration(env);
  const enabled = env.COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED === "true";
  const dailyEnabled = env.COSIGN_DAILY_QUEST_YOUTUBE_SYNC_ENABLED === "true";
  return async function handle(request) {
    const origin = request.headers.get("origin");
    if (request.method === "OPTIONS") {
      if (!origin || !config.allowedWebOrigins.includes(origin)
          || request.headers.get("access-control-request-method")?.toUpperCase() !== "POST") {
        return response(request, config, 403, { error: "origin_not_allowed" });
      }
      return response(request, config, 204, null);
    }
    if (request.method !== "POST") return response(request, config, 405, { error: "method_not_allowed" });
    if (origin && !config.allowedWebOrigins.includes(origin)) return response(request, config, 403, { error: "origin_not_allowed" });
    if ((!enabled && !dailyEnabled) || !config.configured) return response(request, config, 503, { error: "provider_not_configured" });
    const body = await readBody(request);
    if (!body) return response(request, config, 400, { error: "invalid_request" });
    if (body.action === "refresh_daily_posts" ? !dailyEnabled : !enabled)
      return response(request, config, 503, { error: "provider_not_configured" });
    const ownerID = await authenticatedUser(request, config, fetcher);
    if (!ownerID) return response(request, config, 401, { error: "auth_required" });

    let material;
    try {
      material = await rpc(config, fetcher, "begin_youtube_sync_lease", {
        p_creator_user_id: ownerID,
        p_connection_id: body.connection_id,
        p_sync_kind: "campaign",
        p_deal_id: body.action === "refresh_daily_posts" ? null : body.deal_id,
      });
    } catch {
      return response(request, config, 503, { error: "campaign_post_sync_unavailable" });
    }
    if (!material || material.status !== "ready") {
      const errors = {
        permission_required: [409, "permission_required"],
        token_expired: [409, "reconnect_required"],
        connection_unavailable: [404, "connection_unavailable"],
        rate_limited: [429, "try_again_shortly"],
        sync_in_progress: [409, "sync_in_progress"],
      };
      const [status, code] = errors[material?.status] ?? [503, "campaign_post_sync_unavailable"];
      return response(request, config, status, { error: code });
    }
    if (typeof material.sync_id !== "string" || !uuidPattern.test(material.sync_id)) {
      return response(request, config, 503, { error: "campaign_post_sync_unavailable" });
    }
    const lease = {
      p_creator_user_id: ownerID,
      p_connection_id: body.connection_id,
      p_sync_id: material.sync_id,
    };
    const connectionUnavailable = () => response(request, config, 409, { error: "connection_unavailable" });

    try {
      let bundle = await youtubeConnectionInternals.decryptTokenBundle(
        config, ownerID, material.channel_id, material.encrypted_tokens, material.nonce,
      );
      const expiresAt = Date.parse(material.access_expires_at);
      if (!Number.isFinite(expiresAt)) throw new Error("token_unavailable");
      if (expiresAt <= now() + 60_000) {
        const refreshed = await refreshToken({ config, fetcher, bundle, now });
        const encrypted = await youtubeConnectionInternals.encryptTokenBundle(
          config, ownerID, material.channel_id, refreshed.bundle,
        );
        const saved = await rpc(config, fetcher, "refresh_youtube_sync_credentials", {
          ...lease,
          p_sync_kind: "campaign",
          p_encrypted_tokens: encrypted.encrypted_tokens,
          p_nonce: encrypted.nonce,
          p_access_expires_at: refreshed.accessExpiresAt,
          p_granted_scopes: refreshed.bundle.granted_scopes,
        });
        if (saved !== true) return connectionUnavailable();
        bundle = refreshed.bundle;
      }

      const { rows, coverage } = await fetchPublicUploads(
        fetcher, bundle.access_token, material.channel_id, now,
      );
      const saved = await rpc(config, fetcher, "finish_youtube_campaign_media_sync", {
        ...lease,
        p_channel_id: material.channel_id,
        p_rows: rows,
        p_coverage: coverage,
      });
      if (saved === false || saved === null) return connectionUnavailable();
      if (!Number.isSafeInteger(saved) || saved !== rows.length) throw new Error("snapshot_store_failed");
      return response(request, config, 200, {
        ok: true,
        platform: "youtube",
        post_count: saved,
        coverage,
        refreshed_at: new Date(now()).toISOString(),
      });
    } catch (error) {
      if (staleLease(error)) return connectionUnavailable();
      const code = failureCode(error);
      try {
        const failed = await rpc(config, fetcher, "fail_youtube_sync", {
          ...lease, p_sync_kind: "campaign", p_failure_code: code,
        });
        if (failed !== true) return connectionUnavailable();
      } catch (failure) {
        if (staleLease(failure)) return connectionUnavailable();
        return response(request, config, 502, { error: "campaign_post_sync_failed" });
      }
      if (code === "permission_revoked") return response(request, config, 409, { error: "permission_required" });
      if (code === "token_expired") return response(request, config, 409, { error: "reconnect_required" });
      return response(request, config, 502, { error: "campaign_post_sync_failed" });
    }
  };
}

export const youtubeCampaignPostSyncInternals = {
  parsePublicVideos,
  listUploadIDs,
  failureCode,
};
