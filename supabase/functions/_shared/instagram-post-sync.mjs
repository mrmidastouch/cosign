import { instagramPerformanceInternals } from "./instagram-performance.mjs";

const graphBase = "https://graph.facebook.com/v27.0";
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const providerIDPattern = /^[0-9]{1,32}$/;
const maximumItems = 200;
const pageSize = 50;

const { configuration, decryptTokenBundle, failureCode, graphFailureCode } = instagramPerformanceInternals;

function response(request, config, status, body) {
  const headers = new Headers({
    "Cache-Control": "private, no-store",
    "Content-Type": "application/json; charset=utf-8",
    "Referrer-Policy": "no-referrer",
    "Vary": "Origin",
    "X-Content-Type-Options": "nosniff",
  });
  const origin = request.headers.get("origin");
  if (origin && config.allowedOrigins.includes(origin)) {
    headers.set("Access-Control-Allow-Origin", origin);
    headers.set("Access-Control-Allow-Headers", "authorization, apikey, content-type, x-client-info");
    headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
  }
  return new Response(status === 204 ? null : JSON.stringify(body), { status, headers });
}

async function readRequestJSON(request) {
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
    const payload = JSON.parse(new TextDecoder().decode(bytes));
    if (!payload || typeof payload !== "object" || Array.isArray(payload)
      || Object.keys(payload).length !== 3 || payload.action !== "refresh"
      || typeof payload.deal_id !== "string" || !uuidPattern.test(payload.deal_id)
      || typeof payload.connection_id !== "string" || !uuidPattern.test(payload.connection_id)) return null;
    return payload;
  } catch {
    return null;
  }
}

async function authenticatedUser(request, config, fetcher) {
  const authorization = request.headers.get("authorization");
  if (!authorization || !/^Bearer\s+\S+$/i.test(authorization)) return null;
  const result = await fetcher(`${config.supabaseURL}/auth/v1/user`, {
    headers: { apikey: config.publicKey, Authorization: authorization },
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
  });
  if (!result.ok) return null;
  const payload = await result.json().catch(() => null);
  return typeof payload?.id === "string" && uuidPattern.test(payload.id) ? payload.id : null;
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
  if (!result.ok) throw new Error("database_unavailable");
  return payload;
}

function validPermalink(value) {
  if (typeof value !== "string" || value.length > 2048) return false;
  try {
    const url = new URL(value);
    return url.protocol === "https:" && url.hostname === "www.instagram.com"
      && !url.username && !url.password && !url.search && !url.hash
      && /^\/(?:p|reel|tv)\/[A-Za-z0-9_-]+\/?$/.test(url.pathname);
  } catch {
    return false;
  }
}

function parseMediaPage(payload) {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)
    || payload.error || !Array.isArray(payload.data) || payload.data.length > pageSize) {
    throw new Error("provider_error");
  }
  const rows = payload.data.map((item) => {
    const id = item?.id;
    const mediaType = item?.media_type;
    const permalink = item?.permalink;
    const timestamp = item?.timestamp;
    const publishedAt = typeof timestamp === "string" ? Date.parse(timestamp) : NaN;
    if (typeof id !== "string" || !providerIDPattern.test(id)
      || !["IMAGE", "VIDEO", "CAROUSEL_ALBUM"].includes(mediaType)
      || !validPermalink(permalink) || !Number.isFinite(publishedAt)) {
      throw new Error("provider_error");
    }
    return {
      content_id: id,
      content_url: permalink,
      content_created_at: new Date(publishedAt).toISOString(),
      media_type: mediaType,
    };
  });
  const cursor = payload.paging?.cursors?.after;
  if (cursor !== undefined && (typeof cursor !== "string" || cursor.length > 2048)) {
    throw new Error("provider_error");
  }
  const hasMore = typeof payload.paging?.next === "string";
  if (hasMore && !cursor) throw new Error("provider_error");
  return { rows, cursor: cursor ?? null, hasMore };
}

async function fetchMedia(fetcher, token, providerAccountID) {
  const rows = [];
  const seen = new Set();
  let cursor = null;
  let hasMore = false;
  while (rows.length < maximumItems) {
    const url = new URL(`${graphBase}/${providerAccountID}/media`);
    url.searchParams.set("fields", "id,media_type,permalink,timestamp");
    url.searchParams.set("limit", String(pageSize));
    url.searchParams.set("access_token", token);
    if (cursor) url.searchParams.set("after", cursor);
    const result = await fetcher(url.href, {
      headers: { "Cache-Control": "no-cache" },
      redirect: "error",
      signal: AbortSignal.timeout(12_000),
    });
    const payload = await result.json().catch(() => null);
    if (!result.ok || payload?.error) {
      throw new Error(graphFailureCode(result.status, payload?.error));
    }
    const page = parseMediaPage(payload);
    for (const row of page.rows) {
      if (seen.has(row.content_id)) throw new Error("provider_error");
      seen.add(row.content_id);
      rows.push(row);
    }
    hasMore = page.hasMore;
    if (!hasMore) break;
    if (!page.cursor || page.cursor === cursor || page.rows.length === 0) {
      throw new Error("provider_error");
    }
    cursor = page.cursor;
  }
  return { rows, coverage: hasMore ? "partial" : "ready" };
}

export function createInstagramPostSyncHandler({ env, fetcher = fetch, now = () => new Date() }) {
  return async function handleInstagramPostSync(request) {
    const config = configuration(env);
    const enabled = env.COSIGN_INSTAGRAM_POST_SYNC_ENABLED === "true";
    if (request.method === "OPTIONS") {
      const origin = request.headers.get("origin");
      if (!origin || !config.allowedOrigins.includes(origin)
        || request.headers.get("access-control-request-method")?.toUpperCase() !== "POST") {
        return response(request, config, 403, { error: "origin_not_allowed" });
      }
      return response(request, config, 204, null);
    }
    if (request.method !== "POST") return response(request, config, 405, { error: "method_not_allowed" });
    if (!enabled || !config.enabled || !config.ready) {
      return response(request, config, 503, { error: "provider_not_configured" });
    }
    const action = await readRequestJSON(request);
    if (!action) return response(request, config, 400, { error: "invalid_request" });
    const ownerID = await authenticatedUser(request, config, fetcher).catch(() => null);
    if (!ownerID) return response(request, config, 401, { error: "auth_required" });

    const sync = {
      p_creator_user_id: ownerID,
      p_connection_id: action.connection_id,
      p_sync_kind: "campaign",
    };
    let leaseID = null;
    try {
      const source = await rpc(config, fetcher, "begin_instagram_sync_lease", {
        ...sync,
        p_deal_id: action.deal_id,
      });
      if (source?.status === "connection_unavailable") return response(request, config, 404, { error: "connection_unavailable" });
      if (source?.status === "permission_unavailable") return response(request, config, 409, { error: "permission_unavailable" });
      if (source?.status === "rate_limited") return response(request, config, 429, { error: "try_again_shortly" });
      if (source?.status === "sync_in_progress") return response(request, config, 409, { error: "sync_in_progress" });
      if (source?.status !== "ready"
        || typeof source.lease_id !== "string" || !uuidPattern.test(source.lease_id)) {
        throw new Error("token_unavailable");
      }
      leaseID = source.lease_id;
      if (!providerIDPattern.test(source.provider_account_id)
        || !providerIDPattern.test(source.app_scoped_user_id)
        || !Array.isArray(source.granted_scopes)
        || !source.granted_scopes.includes("instagram_basic")) {
        throw new Error("token_unavailable");
      }
      if (typeof source.access_expires_at !== "string"
        || !Number.isFinite(Date.parse(source.access_expires_at))
        || Date.parse(source.access_expires_at) <= now().getTime()) throw new Error("token_expired");

      const bundle = await decryptTokenBundle(
        config, ownerID, source.provider_account_id, source.app_scoped_user_id,
        source.encrypted_tokens, source.nonce
      );
      if (Date.parse(source.access_expires_at) <= now().getTime() + 24 * 60 * 60 * 1000) {
        throw new Error("token_expired");
      }
      const media = await fetchMedia(fetcher, bundle.access_token, source.provider_account_id);
      const retrievedAt = now().toISOString();
      const saved = await rpc(config, fetcher, "finish_instagram_campaign_sync_lease", {
        p_creator_user_id: ownerID,
        p_connection_id: action.connection_id,
        p_lease_id: leaseID,
        p_media: media.rows,
        p_coverage: media.coverage,
        p_retrieved_at: retrievedAt,
      });
      if (saved === false) {
        return response(request, config, 409, { error: "connection_unavailable" });
      }
      if (saved !== true) throw new Error("database_unavailable");
      return response(request, config, 200, {
        ok: true,
        platform: "instagram",
        post_count: media.rows.length,
        coverage: media.coverage,
        refreshed_at: retrievedAt,
      });
    } catch (error) {
      const code = failureCode(error);
      const recorded = leaseID === null ? null : await rpc(config, fetcher, "fail_instagram_sync_lease", {
        ...sync,
        p_lease_id: leaseID,
        p_failure_code: code,
      }).catch(() => null);
      if (recorded === false) {
        return response(request, config, 409, { error: "connection_unavailable" });
      }
      return response(request, config, 502, {
        error: recorded === true && code !== "provider_error"
          ? "reconnect_instagram"
          : "instagram_posts_unavailable",
      });
    }
  };
}

export const instagramPostSyncInternals = { fetchMedia, parseMediaPage, validPermalink };
