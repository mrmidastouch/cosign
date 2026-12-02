import { youtubeConnectionInternals } from "./youtube-connection.mjs";

const reportsEndpoint = "https://youtubeanalytics.googleapis.com/v2/reports";
const tokenEndpoint = "https://oauth2.googleapis.com/token";
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const videoIDPattern = /^[A-Za-z0-9_-]{11}$/;
const requiredHeaders = ["video", "views", "likes", "comments", "shares", "estimatedMinutesWatched"];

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
      if (length > 4096) return null;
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
    return value && typeof value === "object" && !Array.isArray(value) ? value : null;
  } catch {
    return null;
  }
}

async function authenticatedUser(request, config, fetcher) {
  const authorization = request.headers.get("authorization");
  if (!authorization?.startsWith("Bearer ")) return null;
  try {
    const result = await fetcher(`${config.supabaseURL}/auth/v1/user`, {
      headers: { apikey: config.publicKey, authorization },
      signal: AbortSignal.timeout(8000),
    });
    if (!result.ok) return null;
    const value = await result.json();
    return typeof value?.id === "string" && uuidPattern.test(value.id) ? value.id : null;
  } catch {
    return null;
  }
}

async function rpc(config, fetcher, name, parameters) {
  const result = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: config.serviceRoleKey,
      authorization: `Bearer ${config.serviceRoleKey}`,
      "content-type": "application/json",
    },
    body: JSON.stringify(parameters),
    signal: AbortSignal.timeout(12_000),
  });
  const payload = await result.json().catch(() => null);
  if (!result.ok) {
    const error = new Error("database_request_failed");
    error.code = payload?.code;
    throw error;
  }
  return payload;
}

async function parseJsonResponse(result) {
  return await result.json().catch(() => null);
}

function safeCount(value) {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0 ? value : null;
}

function parseReport(payload, periodStart, periodEnd) {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)
      || !Array.isArray(payload.columnHeaders) || payload.columnHeaders.length !== requiredHeaders.length
      || (payload.rows !== undefined && (!Array.isArray(payload.rows) || payload.rows.length > 200))) {
    throw new Error("provider_response_invalid");
  }
  const names = payload.columnHeaders.map((header) => header?.name);
  if (new Set(names).size !== requiredHeaders.length
      || requiredHeaders.some((name) => !names.includes(name))) throw new Error("provider_response_invalid");
  const index = Object.fromEntries(requiredHeaders.map((name) => [name, names.indexOf(name)]));
  const videoIDs = new Set();
  // YouTube omits rows entirely when a valid report has no data.
  return (payload.rows ?? []).map((row) => {
    if (!Array.isArray(row) || row.length !== names.length) throw new Error("provider_response_invalid");
    const videoID = row[index.video];
    const views = safeCount(row[index.views]);
    // YouTube Analytics returns net likes for the reporting period, which can be negative.
    const likesValue = row[index.likes];
    const likes = typeof likesValue === "number" && Number.isSafeInteger(likesValue) ? likesValue : null;
    const comments = safeCount(row[index.comments]);
    const shares = safeCount(row[index.shares]);
    const minutes = safeCount(row[index.estimatedMinutesWatched]);
    if (typeof videoID !== "string" || !videoIDPattern.test(videoID)
        || videoIDs.has(videoID)
        || views === null || likes === null || comments === null
        || shares === null || minutes === null) throw new Error("provider_response_invalid");
    videoIDs.add(videoID);
    return {
      video_id: videoID,
      view_count: views,
      like_count: likes,
      comment_count: comments,
      share_count: shares,
      estimated_minutes_watched: minutes,
    };
  });
}

function utcDate(date) {
  return date.toISOString().slice(0, 10);
}

function reportingWindow(now) {
  const end = new Date(now);
  end.setUTCHours(0, 0, 0, 0);
  end.setUTCDate(end.getUTCDate() - 3);
  const start = new Date(end);
  start.setUTCDate(start.getUTCDate() - 27);
  return { start: utcDate(start), end: utcDate(end) };
}

async function refreshToken({ config, fetcher, bundle, now = () => Date.now() }) {
  const result = await fetcher(tokenEndpoint, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: config.clientID,
      client_secret: config.clientSecret,
      refresh_token: bundle.refresh_token,
      grant_type: "refresh_token",
    }),
    signal: AbortSignal.timeout(12_000),
  });
  const payload = await parseJsonResponse(result);
  if (!result.ok || !payload || typeof payload.access_token !== "string"
      || payload.token_type?.toLowerCase() !== "bearer"
      || !Number.isSafeInteger(payload.expires_in) || payload.expires_in < 60
      || payload.expires_in > 86_400) {
    if (result.status === 400 && payload?.error === "invalid_grant") throw new Error("provider_refresh_expired");
    throw new Error("provider_request_failed");
  }
  if (payload.scope) {
    const granted = youtubeConnectionInternals.parseGrantedScopes(payload.scope);
    if (!granted) throw new Error("provider_scope_invalid");
  }
  return {
    bundle: {
      access_token: payload.access_token,
      refresh_token: typeof payload.refresh_token === "string" ? payload.refresh_token : bundle.refresh_token,
      granted_scopes: bundle.granted_scopes,
    },
    accessExpiresAt: new Date(now() + payload.expires_in * 1000).toISOString(),
  };
}

function errorResponse(request, config, state) {
  const mapping = {
    permission_required: [409, "permission_required"],
    token_expired: [409, "reconnect_required"],
    connection_unavailable: [404, "connection_unavailable"],
  };
  const [status, error] = mapping[state] ?? [503, "performance_unavailable"];
  return response(request, config, status, { error });
}

function classifyFailure(error) {
  if (error?.message === "provider_scope_invalid") return "permission_revoked";
  if (error?.message === "provider_refresh_expired") return "token_expired";
  if (error?.message === "provider_request_failed") return "provider_unavailable";
  return "provider_error";
}

export function createYouTubePerformanceHandler({ env, fetcher = fetch, now = () => Date.now(), logger = console }) {
  const config = youtubeConnectionInternals.configuration(env);
  return async function handle(request) {
    const origin = request.headers.get("origin");
    if (request.method === "OPTIONS") {
      if (!origin || !config.allowedWebOrigins.includes(origin)) return response(request, config, 403, { error: "origin_not_allowed" });
      return response(request, config, 204, {});
    }
    if (request.method !== "POST") return response(request, config, 405, { error: "method_not_allowed" });
    if (origin && !config.allowedWebOrigins.includes(origin)) return response(request, config, 403, { error: "origin_not_allowed" });
    if (!config.configured) return response(request, config, 503, { error: "provider_not_configured" });
    const body = await readBody(request);
    if (!body || Object.keys(body).length !== 2 || body.action !== "refresh"
        || typeof body.connection_id !== "string" || !uuidPattern.test(body.connection_id)) {
      return response(request, config, 400, { error: "invalid_request" });
    }
    const ownerID = await authenticatedUser(request, config, fetcher);
    if (!ownerID) return response(request, config, 401, { error: "auth_required" });

    let material;
    try {
      material = await rpc(config, fetcher, "begin_youtube_performance_sync", {
        p_creator_user_id: ownerID, p_connection_id: body.connection_id,
      });
    } catch {
      return response(request, config, 503, { error: "performance_unavailable" });
    }
    if (!material || material.status !== "ready") return errorResponse(request, config, material?.status);

    let stage = "decrypt_credentials";
    try {
      let bundle = await youtubeConnectionInternals.decryptTokenBundle(
        config, ownerID, material.channel_id, material.encrypted_tokens, material.nonce,
      );
      const accessExpiry = Date.parse(material.access_expires_at);
      if (!Number.isFinite(accessExpiry)) throw new Error("invalid_encrypted_tokens");
      if (accessExpiry <= now() + 60_000) {
        stage = "refresh_credentials";
        const refreshed = await refreshToken({ config, fetcher, bundle, now });
        const encrypted = await youtubeConnectionInternals.encryptTokenBundle(
          config, ownerID, material.channel_id, refreshed.bundle,
        );
        stage = "save_credentials";
        const saved = await rpc(config, fetcher, "refresh_youtube_performance_credentials", {
          p_creator_user_id: ownerID,
          p_connection_id: body.connection_id,
          p_encrypted_tokens: encrypted.encrypted_tokens,
          p_nonce: encrypted.nonce,
          p_access_expires_at: refreshed.accessExpiresAt,
        });
        if (saved !== true) throw new Error("connection_unavailable");
        bundle = refreshed.bundle;
      }

      const period = reportingWindow(now());
      const url = new URL(reportsEndpoint);
      // Use the channel the Creator explicitly selected during OAuth. `MINE`
      // can resolve to a different channel when the Google account manages
      // multiple YouTube channels.
      url.searchParams.set("ids", `channel==${material.channel_id}`);
      url.searchParams.set("startDate", period.start);
      url.searchParams.set("endDate", period.end);
      url.searchParams.set("metrics", "views,likes,comments,shares,estimatedMinutesWatched");
      url.searchParams.set("dimensions", "video");
      url.searchParams.set("sort", "-views");
      url.searchParams.set("maxResults", "200");
      stage = "request_report";
      const reportResponse = await fetcher(url, {
        headers: { authorization: `Bearer ${bundle.access_token}` },
        signal: AbortSignal.timeout(15_000),
      });
      const payload = await parseJsonResponse(reportResponse);
      if (!reportResponse.ok) {
        if (reportResponse.status === 401 || reportResponse.status === 403) throw new Error("provider_scope_invalid");
        throw new Error("provider_request_failed");
      }
      stage = "parse_report";
      const rows = parseReport(payload, period.start, period.end);
      const snapshotWriter = env.COSIGN_DAILY_QUEST_METRIC_EVIDENCE_ENABLED === "true"
        ? "record_youtube_performance_snapshot_with_daily_evidence"
        : "record_youtube_performance_snapshot";
      stage = "save_snapshot";
      const savedCount = await rpc(config, fetcher, snapshotWriter, {
        p_creator_user_id: ownerID,
        p_connection_id: body.connection_id,
        p_channel_id: material.channel_id,
        p_period_start: period.start,
        p_period_end: period.end,
        p_rows: rows,
      });
      if (!Number.isSafeInteger(savedCount) || savedCount !== rows.length) throw new Error("snapshot_store_failed");
      return response(request, config, 200, {
        ok: true,
        platform: "youtube",
        video_count: savedCount,
        reporting_period: "28d",
        period_start: period.start,
        period_end: period.end,
        refreshed_at: new Date(now()).toISOString(),
      });
    } catch (error) {
      const failureCode = classifyFailure(error);
      // Only fixed stage and category labels are logged; never log provider data or credentials.
      logger.warn("youtube_performance_refresh_failed", { stage, failure_code: failureCode });
      await rpc(config, fetcher, "fail_youtube_performance_sync", {
        p_creator_user_id: ownerID,
        p_connection_id: body.connection_id,
        p_failure_code: failureCode,
      }).catch(() => null);
      if (failureCode === "permission_revoked") return response(request, config, 409, { error: "permission_required" });
      if (failureCode === "token_expired") return response(request, config, 409, { error: "reconnect_required" });
      return response(request, config, 502, { error: "performance_refresh_failed" });
    }
  };
}

export const youtubePerformanceInternals = { safeCount, parseReport, reportingWindow, classifyFailure };
