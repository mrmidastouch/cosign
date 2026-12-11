const graphBase = "https://graph.facebook.com/v27.0";
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const providerIDPattern = /^[0-9]{1,32}$/;
const requiredScope = "instagram_basic";

function envValue(env, key) {
  const value = env[key];
  return typeof value === "string" && value.trim() ? value.trim() : null;
}

function parseOrigin(value) {
  try {
    const url = new URL(value);
    const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
    if ((!loopback && url.protocol !== "https:")
      || (loopback && !["http:", "https:"].includes(url.protocol))
      || url.username || url.password || url.pathname !== "/" || url.search || url.hash) return null;
    return url.origin;
  } catch {
    return null;
  }
}

function configuredKey(env, names) {
  for (const name of names) {
    const raw = envValue(env, name);
    if (!raw) continue;
    try {
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed.default === "string") return parsed.default;
    } catch {
      return raw;
    }
  }
  return null;
}

function configuration(env) {
  const supabaseURL = envValue(env, "SUPABASE_URL");
  let normalizedURL = null;
  try {
    const parsed = new URL(supabaseURL ?? "");
    const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(parsed.hostname);
    if ((parsed.protocol === "https:" || (loopback && parsed.protocol === "http:"))
      && !parsed.username && !parsed.password && parsed.pathname === "/"
      && !parsed.search && !parsed.hash) normalizedURL = parsed.origin;
  } catch {
    // Stay disabled until an exact backend origin is available.
  }
  const allowedOrigins = (envValue(env, "COSIGN_INSTAGRAM_ALLOWED_WEB_ORIGINS") ?? "")
    .split(",").map((value) => parseOrigin(value.trim())).filter(Boolean);
  const tokenKey = decodeBase64(envValue(env, "COSIGN_INSTAGRAM_TOKEN_ENCRYPTION_KEY"));
  const publicKey = configuredKey(env, [
    "SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_PUBLISHABLE_KEY", "SUPABASE_ANON_KEY",
  ]);
  const serviceRoleKey = configuredKey(env, [
    "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY",
  ]);
  return {
    enabled: envValue(env, "COSIGN_INSTAGRAM_ENABLED") === "true"
      && (envValue(env, "COSIGN_INSTAGRAM_ADVANCED_ACCESS_APPROVED") === "true"
        || envValue(env, "COSIGN_INSTAGRAM_STANDARD_ACCESS_TEST_APPROVED") === "true"),
    supabaseURL: normalizedURL,
    publicKey,
    serviceRoleKey,
    tokenKey,
    allowedOrigins,
    ready: Boolean(normalizedURL && publicKey && serviceRoleKey && tokenKey?.byteLength === 32),
  };
}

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

function decodeBase64URL(value) {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]+$/.test(value)) return null;
  const padding = "=".repeat((4 - value.length % 4) % 4);
  try {
    const binary = atob(value.replaceAll("-", "+").replaceAll("_", "/") + padding);
    return Uint8Array.from(binary, (character) => character.charCodeAt(0));
  } catch {
    return null;
  }
}

function decodeBase64(value) {
  if (typeof value !== "string"
    || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(value)) return null;
  try {
    const binary = atob(value);
    return Uint8Array.from(binary, (character) => character.charCodeAt(0));
  } catch {
    return null;
  }
}

function encodeBase64URL(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/g, "");
}

async function decryptTokenBundle(config, ownerID, providerAccountID, appScopedUserID, encrypted, nonce) {
  const ciphertext = decodeBase64URL(encrypted);
  const iv = decodeBase64URL(nonce);
  if (!ciphertext || ciphertext.byteLength < 16 || ciphertext.byteLength > 16_384
    || !iv || iv.byteLength !== 12) throw new Error("token_unavailable");
  const key = await crypto.subtle.importKey("raw", config.tokenKey, "AES-GCM", false, ["decrypt"]);
  const additionalData = new TextEncoder().encode(
    `cosign:instagram:v1:${ownerID}:${providerAccountID}`
  );
  const plaintext = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv, additionalData, tagLength: 128 }, key, ciphertext
  );
  const bundle = JSON.parse(new TextDecoder().decode(plaintext));
  if (!bundle || typeof bundle !== "object" || Array.isArray(bundle)
    || typeof bundle.access_token !== "string" || bundle.access_token.length < 20
    || bundle.access_token.length > 8192
    || bundle.app_scoped_user_id !== appScopedUserID
    || !Array.isArray(bundle.scopes) || !bundle.scopes.includes(requiredScope)) {
    throw new Error("token_unavailable");
  }
  return bundle;
}

async function encryptTokenBundle(config, ownerID, providerAccountID, bundle) {
  const key = await crypto.subtle.importKey("raw", config.tokenKey, "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const additionalData = new TextEncoder().encode(
    `cosign:instagram:v1:${ownerID}:${providerAccountID}`
  );
  const ciphertext = await crypto.subtle.encrypt(
    { name: "AES-GCM", iv, additionalData, tagLength: 128 },
    key,
    new TextEncoder().encode(JSON.stringify(bundle))
  );
  return {
    encrypted_tokens: encodeBase64URL(new Uint8Array(ciphertext)),
    nonce: encodeBase64URL(iv),
  };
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
      || Object.keys(payload).length !== 2 || payload.action !== "refresh"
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

async function fetchProfile(fetcher, token, providerAccountID) {
  const url = new URL(`${graphBase}/${providerAccountID}`);
  url.searchParams.set("fields", "id,username,followers_count,media_count");
  url.searchParams.set("access_token", token);
  const result = await fetcher(url.href, {
    headers: { "Cache-Control": "no-cache" },
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  const payload = await result.json().catch(() => null);
  if (!result.ok || !payload || typeof payload !== "object" || payload.error) {
    throw new Error(graphFailureCode(result.status, payload?.error));
  }
  const followers = payload.followers_count;
  const media = payload.media_count;
  if (payload.id !== providerAccountID
    || !Number.isSafeInteger(followers) || followers < 0
    || !Number.isSafeInteger(media) || media < 0) throw new Error("provider_error");
  return { follower_count: followers, media_count: media };
}

function graphFailureCode(status, error) {
  if (status === 429 || status >= 500 || error?.is_transient === true) return "provider_error";
  const code = error?.code;
  if (code === 190 || code === 102) return "token_expired";
  if (code === 10 || (Number.isInteger(code) && code >= 200 && code <= 299)) {
    return "permission_revoked";
  }
  return "provider_error";
}

function failureCode(error) {
  return error instanceof Error && error.message === "token_expired"
    ? "token_expired"
    : error instanceof Error && error.message === "permission_revoked"
      ? "permission_revoked"
      : "provider_error";
}

export function createInstagramPerformanceHandler({
  env,
  fetcher = fetch,
  now = () => new Date(),
}) {
  return async function handleInstagramPerformance(request) {
    const config = configuration(env);
    if (request.method === "OPTIONS") {
      const origin = request.headers.get("origin");
      if (!origin || !config.allowedOrigins.includes(origin)
        || request.headers.get("access-control-request-method")?.toUpperCase() !== "POST") {
        return response(request, config, 403, { error: "origin_not_allowed" });
      }
      return response(request, config, 204, null);
    }
    if (request.method !== "POST") return response(request, config, 405, { error: "method_not_allowed" });
    if (!config.enabled || !config.ready) {
      return response(request, config, 503, { error: "provider_not_configured" });
    }
    const action = await readRequestJSON(request);
    if (!action) return response(request, config, 400, { error: "invalid_request" });
    const ownerID = await authenticatedUser(request, config, fetcher).catch(() => null);
    if (!ownerID) return response(request, config, 401, { error: "auth_required" });

    const sync = {
      p_creator_user_id: ownerID,
      p_connection_id: action.connection_id,
      p_sync_kind: "performance",
    };
    let leaseID = null;
    try {
      const source = await rpc(config, fetcher, "begin_instagram_sync_lease", {
        ...sync,
        p_deal_id: null,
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
        || !Array.isArray(source.granted_scopes) || !source.granted_scopes.includes(requiredScope)) {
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
      const values = await fetchProfile(fetcher, bundle.access_token, source.provider_account_id);
      const retrievedAt = now().toISOString();
      const saved = await rpc(config, fetcher, "finish_instagram_performance_sync_lease", {
        p_creator_user_id: ownerID,
        p_connection_id: action.connection_id,
        p_lease_id: leaseID,
        p_record_daily_evidence: env.COSIGN_DAILY_QUEST_METRIC_EVIDENCE_ENABLED === "true",
        p_follower_count: values.follower_count,
        p_media_count: values.media_count,
        p_retrieved_at: retrievedAt,
      });
      if (saved === false) {
        return response(request, config, 409, { error: "connection_unavailable" });
      }
      if (saved !== true) throw new Error("database_unavailable");
      return response(request, config, 200, {
        ok: true,
        platform: "instagram",
        reporting_period: "current_profile_snapshot",
        follower_count: values.follower_count,
        media_count: values.media_count,
        retrieved_at: retrievedAt,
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
          : "instagram_metrics_unavailable",
      });
    }
  };
}

export const instagramPerformanceInternals = {
  configuration,
  decryptTokenBundle,
  encryptTokenBundle,
  failureCode,
  fetchProfile,
  graphFailureCode,
  readRequestJSON,
};
