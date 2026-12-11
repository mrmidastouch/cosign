const tiktokAuthorizeEndpoint = "https://www.tiktok.com/v2/auth/authorize/";
const tiktokTokenEndpoint = "https://open.tiktokapis.com/v2/oauth/token/";
const tiktokUserInfoEndpoint = "https://open.tiktokapis.com/v2/user/info/";
const tiktokRevokeEndpoint = "https://open.tiktokapis.com/v2/oauth/revoke/";
const requiredScope = "user.info.basic";
const iosCallbackURI = "https://join-cosign.com/auth/tiktok/callback";
const performanceScopes = [requiredScope, "video.list"];
const allowedScopes = new Set(performanceScopes);
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const statePattern = /^[A-Za-z0-9_-]{43}$/;
const verifierPattern = /^[A-Za-z0-9._~-]{43,128}$/;
const maxBodyBytes = 8192;

function envValue(env, name) {
  const value = env[name];
  if (typeof value === "string" && value.trim()) return value.trim();
  return null;
}

function configuredKey(env, names) {
  for (const name of names) {
    const value = envValue(env, name);
    if (!value) continue;
    try {
      const parsed = JSON.parse(value);
      if (parsed && typeof parsed === "object" && typeof parsed.default === "string") {
        return parsed.default;
      }
    } catch {
      return value;
    }
  }
  return null;
}

function parseOrigin(value, { allowLoopback = false } = {}) {
  try {
    const url = new URL(value);
    const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
    if ((!loopback && url.protocol !== "https:")
      || (loopback && (!allowLoopback || !["http:", "https:"].includes(url.protocol)))
      || url.username || url.password || url.pathname !== "/" || url.search || url.hash) {
      return null;
    }
    return url.origin;
  } catch {
    return null;
  }
}

function parseStaticHttpsURL(value) {
  try {
    const url = new URL(value);
    if (url.protocol !== "https:" || url.username || url.password || url.search || url.hash) return null;
    return url;
  } catch {
    return null;
  }
}

function decodeBase64(value) {
  if (typeof value !== "string" || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(value)) {
    return null;
  }
  try {
    const binary = atob(value);
    return Uint8Array.from(binary, (character) => character.charCodeAt(0));
  } catch {
    return null;
  }
}

function encodeBase64URL(bytes) {
  let binary = "";
  for (const value of bytes) binary += String.fromCharCode(value);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/g, "");
}

function decodeBase64URL(value) {
  if (typeof value !== "string" || !/^[A-Za-z0-9_-]+$/.test(value)) return null;
  const padding = "=".repeat((4 - (value.length % 4)) % 4);
  try {
    const binary = atob(value.replaceAll("-", "+").replaceAll("_", "/") + padding);
    return Uint8Array.from(binary, (character) => character.charCodeAt(0));
  } catch {
    return null;
  }
}

function tiktokConfiguration(env) {
  const featureEnabled = envValue(env, "COSIGN_TIKTOK_ENABLED") === "true";
  const videoListEnabled = envValue(env, "COSIGN_TIKTOK_VIDEO_LIST_ENABLED") === "true";
  const clientKey = envValue(env, "COSIGN_TIKTOK_CLIENT_KEY");
  const clientSecret = envValue(env, "COSIGN_TIKTOK_CLIENT_SECRET");
  const supabaseURLValue = envValue(env, "SUPABASE_URL");
  const publicKey = configuredKey(env, [
    "SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_PUBLISHABLE_KEY", "SUPABASE_ANON_KEY",
  ]);
  const serviceRoleKey = configuredKey(env, [
    "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY",
  ]);
  const encryptionKey = decodeBase64(envValue(env, "COSIGN_TIKTOK_TOKEN_ENCRYPTION_KEY"));
  let supabaseURL = null;
  let functionURI = null;
  try {
    const parsed = new URL(supabaseURLValue ?? "");
    const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(parsed.hostname);
    const validOrigin = parsed.protocol === "https:" || (loopback && parsed.protocol === "http:");
    if (validOrigin && !parsed.username && !parsed.password && parsed.pathname === "/"
      && !parsed.search && !parsed.hash) {
      supabaseURL = parsed.origin;
      functionURI = new URL("/functions/v1/tiktok-connection", supabaseURL).href;
    }
  } catch {
    // The provider remains unavailable until the trusted project URL is configured.
  }
  const backendConfigured = Boolean(supabaseURL && publicKey && serviceRoleKey);
  const tokenManagementConfigured = Boolean(
    clientKey && clientSecret && encryptionKey?.byteLength === 32
  );
  const baseConfigured = featureEnabled && backendConfigured && tokenManagementConfigured;
  let iosRedirectURI = null;
  const parsedIOSURI = parseStaticHttpsURL(envValue(env, "COSIGN_TIKTOK_IOS_REDIRECT_URI"));
  if (parsedIOSURI?.href === iosCallbackURI) iosRedirectURI = parsedIOSURI.href;

  const allowedWebOrigins = (envValue(env, "COSIGN_TIKTOK_ALLOWED_WEB_ORIGINS") ?? "")
    .split(",")
    .map((value) => parseOrigin(value.trim(), { allowLoopback: true }))
    .filter((value) => value !== null);
  const rawWebRedirect = parseStaticHttpsURL(envValue(env, "COSIGN_TIKTOK_WEB_REDIRECT_URI"));
  const webRedirectURI = rawWebRedirect?.href === functionURI ? rawWebRedirect.href : null;
  const completionURL = parseStaticHttpsURL(envValue(env, "COSIGN_TIKTOK_WEB_COMPLETION_URL"));
  const webConfigured = baseConfigured && Boolean(
    webRedirectURI && completionURL && allowedWebOrigins.includes(completionURL.origin)
  );
  return {
    featureEnabled,
    videoListEnabled,
    clientKey,
    clientSecret,
    supabaseURL,
    functionURI,
    publicKey,
    serviceRoleKey,
    encryptionKey,
    iosRedirectURI,
    webRedirectURI,
    completionURL: completionURL?.href ?? null,
    allowedWebOrigins,
    backendConfigured,
    tokenManagementConfigured,
    baseConfigured,
    performanceConfigured: baseConfigured && videoListEnabled,
    iosConfigured: baseConfigured && Boolean(iosRedirectURI),
    webConfigured,
  };
}

function responseHeaders(origin, config, { cors = true } = {}) {
  const headers = new Headers({
    "Cache-Control": "private, no-store",
    "Content-Type": "application/json; charset=utf-8",
    "Referrer-Policy": "no-referrer",
    "Vary": "Origin",
    "X-Content-Type-Options": "nosniff",
  });
  if (cors && origin && config.allowedWebOrigins.includes(origin)) {
    headers.set("Access-Control-Allow-Origin", origin);
    headers.set("Access-Control-Allow-Headers", "authorization, apikey, content-type, x-client-info");
    headers.set("Access-Control-Allow-Methods", "GET, POST, OPTIONS");
    headers.set("Access-Control-Max-Age", "600");
  }
  return headers;
}

function jsonResponse(request, config, body, status, options = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: responseHeaders(request.headers.get("origin"), config, options),
  });
}

function errorResponse(request, config, error, status = 400) {
  return jsonResponse(request, config, { error }, status);
}

async function readRequestJSON(request) {
  if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
    return { ok: false, code: "invalid_request", status: 415 };
  }
  const contentLength = Number(request.headers.get("content-length") ?? "0");
  if (!Number.isFinite(contentLength) || contentLength > maxBodyBytes) {
    return { ok: false, code: "invalid_request", status: 413 };
  }
  if (!request.body) return { ok: false, code: "invalid_request", status: 400 };
  const reader = request.body.getReader();
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBodyBytes) {
        await reader.cancel();
        return { ok: false, code: "invalid_request", status: 413 };
      }
      chunks.push(value);
    }
  } catch {
    return { ok: false, code: "invalid_request", status: 400 };
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return { ok: true, value: JSON.parse(new TextDecoder().decode(bytes)) };
  } catch {
    return { ok: false, code: "invalid_request", status: 400 };
  }
}

function parseBody(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const keys = Object.keys(value);
  if (value.action === "start" && keys.length === 2
    && ["action", "surface"].every((key) => keys.includes(key))
    && ["web", "ios"].includes(value.surface)) {
    return { action: "start", surface: value.surface };
  }
  if (value.action === "start_performance"
    && (keys.length === 2 || keys.length === 3)
    && ["action", "surface"].every((key) => keys.includes(key))
    && keys.every((key) => ["action", "surface", "target_connection_id"].includes(key))
    && ["web", "ios"].includes(value.surface)
    && (value.target_connection_id === undefined
      || typeof value.target_connection_id === "string" && uuidPattern.test(value.target_connection_id))) {
    return {
      action: "start_performance",
      surface: value.surface,
      targetConnectionID: value.target_connection_id ?? null,
    };
  }
  if (value.action === "complete" && keys.length === 5
    && ["action", "surface", "state", "code", "code_verifier"].every((key) => keys.includes(key))
    && value.surface === "ios"
    && typeof value.state === "string" && statePattern.test(value.state)
    && typeof value.code === "string" && value.code.length > 0 && value.code.length <= 4096
    && typeof value.code_verifier === "string" && verifierPattern.test(value.code_verifier)) {
    return {
      action: "complete",
      surface: "ios",
      state: value.state,
      code: value.code,
      code_verifier: value.code_verifier,
    };
  }
  if (value.action === "cancel" && keys.length === 2
    && ["action", "state"].every((key) => keys.includes(key))
    && typeof value.state === "string" && statePattern.test(value.state)) {
    return { action: "cancel", state: value.state };
  }
  if (value.action === "disconnect" && keys.length === 2
    && ["action", "connection_id"].every((key) => keys.includes(key))
    && typeof value.connection_id === "string" && uuidPattern.test(value.connection_id)) {
    return { action: "disconnect", connection_id: value.connection_id };
  }
  return null;
}

function hashState(rawState) {
  return crypto.subtle.digest("SHA-256", new TextEncoder().encode(rawState))
    .then((digest) => [...new Uint8Array(digest)].map((value) => value.toString(16).padStart(2, "0")).join(""));
}

function randomState() {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return encodeBase64URL(bytes);
}

async function encryptTokenBundle(keyBytes, ownerID, providerAccountID, tokenBundle) {
  const key = await crypto.subtle.importKey("raw", keyBytes, "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const additionalData = new TextEncoder().encode(
    `cosign:tiktok:v1:${ownerID}:${providerAccountID}`
  );
  const ciphertext = await crypto.subtle.encrypt({
    name: "AES-GCM",
    iv,
    additionalData,
    tagLength: 128,
  }, key, new TextEncoder().encode(JSON.stringify(tokenBundle)));
  return { encrypted_tokens: encodeBase64URL(new Uint8Array(ciphertext)), nonce: encodeBase64URL(iv) };
}

async function decryptTokenBundle(keyBytes, ownerID, providerAccountID, encrypted, nonce) {
  const ciphertext = decodeBase64URL(encrypted);
  const iv = decodeBase64URL(nonce);
  if (!ciphertext || !iv || iv.byteLength !== 12) throw new Error("invalid_encrypted_tokens");
  const key = await crypto.subtle.importKey("raw", keyBytes, "AES-GCM", false, ["decrypt"]);
  const additionalData = new TextEncoder().encode(
    `cosign:tiktok:v1:${ownerID}:${providerAccountID}`
  );
  const plaintext = await crypto.subtle.decrypt({
    name: "AES-GCM",
    iv,
    additionalData,
    tagLength: 128,
  }, key, ciphertext);
  const value = JSON.parse(new TextDecoder().decode(plaintext));
  if (!value || typeof value.access_token !== "string"
    || typeof value.refresh_token !== "string"
    || typeof value.open_id !== "string"
    || !Array.isArray(value.scopes)) throw new Error("invalid_encrypted_tokens");
  return value;
}

function normalizeProviderScopes(value) {
  if (typeof value !== "string") return [];
  return [...new Set(value.split(",").map((scope) => scope.trim()).filter(Boolean))].sort();
}

function safeProviderDisplayName(value) {
  if (typeof value !== "string") return null;
  const normalized = value.normalize("NFC")
    .replace(/[\u0000-\u001f\u007f-\u009f]/g, "")
    .trim();
  const limited = [...normalized].slice(0, 120).join("");
  return limited || null;
}

function parseTokenResponse(
  payload,
  now = () => Date.now(),
  requiredScopes = [requiredScope],
  maximumScopes = allowedScopes,
) {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) throw new Error("provider_response_invalid");
  if (payload.token_type !== "Bearer"
    || typeof payload.open_id !== "string" || !payload.open_id.trim() || payload.open_id.length > 256
    || typeof payload.access_token !== "string" || !payload.access_token || payload.access_token.length > 8192
    || typeof payload.refresh_token !== "string" || !payload.refresh_token || payload.refresh_token.length > 8192
    || !Number.isSafeInteger(payload.expires_in) || payload.expires_in < 1 || payload.expires_in > 90 * 24 * 60 * 60
    || !Number.isSafeInteger(payload.refresh_expires_in) || payload.refresh_expires_in < 1 || payload.refresh_expires_in > 5 * 365 * 24 * 60 * 60) {
    throw new Error("provider_response_invalid");
  }
  const scopes = normalizeProviderScopes(payload.scope);
  if (!scopes.includes(requiredScope) || scopes.some((scope) => !maximumScopes.has(scope))
    || requiredScopes.some((scope) => !scopes.includes(scope))) {
    throw new Error("provider_scope_invalid");
  }
  return {
    access_token: payload.access_token,
    refresh_token: payload.refresh_token,
    open_id: payload.open_id,
    scopes,
    access_expires_at: new Date(now() + payload.expires_in * 1000).toISOString(),
    refresh_expires_at: new Date(now() + payload.refresh_expires_in * 1000).toISOString(),
  };
}

async function readProviderJSON(response, tokenRenewal = false) {
  if (!response.ok && !tokenRenewal) throw new Error("provider_request_failed");
  const payload = await response.json().catch(() => null);
  if (tokenRenewal && [400, 401].includes(response.status) && payload?.error === "invalid_grant") {
    throw new Error("provider_refresh_expired");
  }
  if (!response.ok) throw new Error("provider_request_failed");
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    throw new Error("provider_response_invalid");
  }
  return payload;
}

function formBody(entries) {
  const parameters = new URLSearchParams();
  for (const [key, value] of Object.entries(entries)) {
    if (value !== undefined && value !== null) parameters.set(key, String(value));
  }
  return parameters.toString();
}

async function exchangeToken({ config, code, surface, codeVerifier,
  requiredScopes = [requiredScope], fetcher, now }) {
  const body = {
    client_key: config.clientKey,
    client_secret: config.clientSecret,
    code,
    grant_type: "authorization_code",
    redirect_uri: surface === "web" ? config.webRedirectURI : config.iosRedirectURI,
    ...(surface === "ios" ? { code_verifier: codeVerifier } : {}),
  };
  const response = await fetcher(tiktokTokenEndpoint, {
    method: "POST",
    headers: {
      "Cache-Control": "no-cache",
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body: formBody(body),
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  // A new consent flow may store only permissions the user explicitly
  // requested. Provider responses containing a previously granted extra scope
  // must not silently upgrade a basic identity connection.
  return parseTokenResponse(await readProviderJSON(response), now, requiredScopes, new Set(requiredScopes));
}

async function refreshToken({ config, refresh, maximumScopes = allowedScopes, fetcher, now }) {
  const response = await fetcher(tiktokTokenEndpoint, {
    method: "POST",
    headers: {
      "Cache-Control": "no-cache",
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body: formBody({
      client_key: config.clientKey,
      client_secret: config.clientSecret,
      grant_type: "refresh_token",
      refresh_token: refresh.refresh_token,
    }),
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  // A refresh can retain or lose a permission, but must never grant a new one
  // beyond the exact permissions stored with the existing connection.
  return parseTokenResponse(await readProviderJSON(response, true), now, [requiredScope], new Set(maximumScopes));
}

async function revokeToken({ config, accessToken, fetcher }) {
  const response = await fetcher(tiktokRevokeEndpoint, {
    method: "POST",
    headers: {
      "Cache-Control": "no-cache",
      "Content-Type": "application/x-www-form-urlencoded",
    },
    body: formBody({
      client_key: config.clientKey,
      client_secret: config.clientSecret,
      token: accessToken,
    }),
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  if (!response.ok) throw new Error("provider_revocation_failed");
  const payload = await response.json().catch(() => null);
  if (!payload || payload.error?.code !== "ok") {
    throw new Error("provider_revocation_failed");
  }
}

async function rpc(config, fetcher, name, parameters) {
  const headers = {
    apikey: config.serviceRoleKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  // Supabase secret API keys are accepted through apikey, but are not JWTs
  // and must not be sent as an Authorization bearer token.
  if (!config.serviceRoleKey.startsWith("sb_secret_")) {
    headers.Authorization = `Bearer ${config.serviceRoleKey}`;
  }
  const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers,
    body: JSON.stringify(parameters),
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  if (!response.ok) {
    const payload = await response.json().catch(() => ({}));
    const message = typeof payload.message === "string" ? payload.message : "";
    throw new Error(message || "tiktok_backend_unavailable");
  }
  const body = await response.json().catch(() => null);
  return body;
}

async function authenticatedUser(request, config, fetcher) {
  const authorization = request.headers.get("authorization");
  if (!authorization || !/^Bearer\s+\S+$/i.test(authorization)) return null;
  const response = await fetcher(`${config.supabaseURL}/auth/v1/user`, {
    headers: { apikey: config.publicKey, Authorization: authorization },
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) return null;
  const payload = await response.json().catch(() => null);
  if (!payload || typeof payload.id !== "string" || !uuidPattern.test(payload.id)) return null;
  return payload.id;
}

function trustedRequestOrigin(request, config) {
  const origin = request.headers.get("origin");
  if (!origin) return true;
  return config.allowedWebOrigins.includes(origin);
}

function authorizeURL(config, state, scopes = [requiredScope]) {
  const url = new URL(tiktokAuthorizeEndpoint);
  url.searchParams.set("client_key", config.clientKey);
  url.searchParams.set("response_type", "code");
  url.searchParams.set("scope", scopes.join(","));
  url.searchParams.set("redirect_uri", config.webRedirectURI);
  url.searchParams.set("state", state);
  url.searchParams.set("disable_auto_auth", "1");
  return url.href;
}

function completionURL(config, result, performance = false) {
  const url = new URL(config.completionURL);
  url.searchParams.set("provider", "tiktok");
  url.searchParams.set("result", result);
  if (performance) url.searchParams.set("purpose", "performance");
  return url.href;
}

function redirectResponse(location, status = 303) {
  return new Response(null, {
    status,
    headers: new Headers({
      "Cache-Control": "private, no-store",
      "Location": location,
      "Referrer-Policy": "no-referrer",
      "Vary": "Origin",
      "X-Content-Type-Options": "nosniff",
    }),
  });
}

function callbackFailurePage(status = 400) {
  return new Response(
    "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><meta name=\"referrer\" content=\"no-referrer\"><title>Cosign account connection</title><body><main><h1>Connection could not be completed</h1><p>Return to Cosign and try connecting your TikTok account again.</p></main></body></html>",
    {
      status,
      headers: new Headers({
        "Cache-Control": "private, no-store",
        "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
        "Content-Type": "text/html; charset=utf-8",
        "Referrer-Policy": "no-referrer",
        "X-Content-Type-Options": "nosniff",
      }),
    },
  );
}

async function fetchAndVerifyIdentity({ config, token, fetcher }) {
  const url = new URL(tiktokUserInfoEndpoint);
  url.searchParams.set("fields", "open_id,display_name");
  const response = await fetcher(url.href, {
    headers: { Authorization: `Bearer ${token.access_token}` },
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  const payload = await readProviderJSON(response);
  if (payload.error?.code !== "ok") throw new Error("provider_identity_lookup_failed");
  const identity = payload.data?.user;
  if (!identity || identity.open_id !== token.open_id) {
    throw new Error("provider_identity_mismatch");
  }
  return {
    provider_account_id: identity.open_id,
    provider_display_name: safeProviderDisplayName(identity.display_name),
  };
}

async function completeClaimedAttempt({
  config,
  stateHash,
  ownerID,
  surface,
  code,
  codeVerifier,
  fetcher,
  now,
}) {
  let failure = "token_exchange_failed";
  try {
    const requiredScopes = await rpc(config, fetcher, "get_tiktok_oauth_attempt_scopes", {
      p_state_hash: stateHash,
    });
    if (!Array.isArray(requiredScopes) || !requiredScopes.includes(requiredScope)
        || requiredScopes.some((scope) => !allowedScopes.has(scope))) {
      throw new Error("tiktok_oauth_attempt_unavailable");
    }
    if (!config.videoListEnabled && requiredScopes.includes("video.list")) {
      failure = "provider_scope_not_configured";
      throw new Error("provider_scope_not_configured");
    }
    const token = await exchangeToken({
      config,
      code,
      surface,
      codeVerifier,
      requiredScopes,
      fetcher,
      now,
    });
    failure = "identity_verification_failed";
    const identity = await fetchAndVerifyIdentity({ config, token, fetcher });
    const encrypted = await encryptTokenBundle(
      config.encryptionKey,
      ownerID,
      identity.provider_account_id,
      token,
    );
    failure = "connection_store_failed";
    const connection = await rpc(config, fetcher, "store_tiktok_oauth_connection", {
      p_state_hash: stateHash,
      p_provider_account_id: identity.provider_account_id,
      p_provider_display_name: identity.provider_display_name,
      p_encrypted_tokens: encrypted.encrypted_tokens,
      p_nonce: encrypted.nonce,
      p_access_expires_at: token.access_expires_at,
      p_refresh_expires_at: token.refresh_expires_at,
      p_granted_scopes: token.scopes,
    });
    if (!connection || typeof connection.id !== "string"
      || connection.platform !== "tiktok" || connection.state !== "connected") {
      throw new Error("connection_store_failed");
    }
    return connection;
  } catch (error) {
    await rpc(config, fetcher, "fail_tiktok_oauth_attempt", {
      p_state_hash: stateHash,
      p_failure_code: failure,
    }).catch(() => null);
    throw error;
  }
}

function parseCallbackQuery(url) {
  const allowed = new Set(["code", "state", "scopes", "error", "error_description"]);
  for (const key of url.searchParams.keys()) {
    if (!allowed.has(key)) return null;
    if (url.searchParams.getAll(key).length !== 1) return null;
  }
  const state = url.searchParams.get("state");
  const code = url.searchParams.get("code");
  const providerError = url.searchParams.get("error");
  if (!state || !statePattern.test(state)
    || code !== null && (code.length === 0 || code.length > 4096)
    || providerError !== null && providerError.length > 128) return null;
  if ((code !== null) === (providerError !== null)) return null;
  return { state, code, providerError };
}

function sqlErrorCode(error) {
  const message = error instanceof Error ? error.message : "";
  if (message.includes("tiktok_oauth_rate_limited")) return ["rate_limited", 429];
  if (message.includes("tiktok_creator_required")) return ["creator_required", 403];
  if (message.includes("tiktok_identity_already_linked")) return ["account_already_linked", 409];
  if (message.includes("tiktok_revocation_pending")) return ["revocation_pending", 409];
  if (message.includes("tiktok_performance_target_required")) return ["performance_target_required", 409];
  if (message.includes("tiktok_performance_target_unavailable")) return ["performance_target_unavailable", 409];
  if (message.includes("tiktok_oauth_attempt_unavailable")) return ["authorization_expired", 410];
  return ["tiktok_connection_unavailable", 503];
}

async function disconnectConnection({ config, ownerID, connectionID, fetcher, now }) {
  const material = await rpc(config, fetcher, "get_tiktok_disconnect_material", {
    p_creator_user_id: ownerID,
    p_connection_id: connectionID,
  });
  if (!material || material.id !== connectionID
    || !["connected", "sync_pending", "healthy", "permission_limited", "disconnected", "revoked"].includes(material.state)) {
    throw new Error("tiktok_connection_unavailable");
  }
  if (material.state === "revoked" && !material.credentials_present) {
    return { id: connectionID, state: "revoked", provider_revocation: "complete" };
  }
  if (!material.credentials_present) {
    return rpc(config, fetcher, "finish_tiktok_disconnect", {
      p_creator_user_id: ownerID,
      p_connection_id: connectionID,
      p_revoked: false,
    });
  }
  if (!config.tokenManagementConfigured) {
    return rpc(config, fetcher, "finish_tiktok_disconnect", {
      p_creator_user_id: ownerID,
      p_connection_id: connectionID,
      p_revoked: false,
    });
  }

  try {
    let bundle = await decryptTokenBundle(
      config.encryptionKey,
      ownerID,
      material.provider_account_id,
      material.encrypted_tokens,
      material.nonce,
    );
    const expiresAt = Date.parse(material.access_expires_at);
    if (!Number.isFinite(expiresAt)) throw new Error("invalid_encrypted_tokens");
    if (expiresAt <= now() + 60_000) {
      const refreshExpiresAt = Date.parse(material.refresh_expires_at);
      if (!Number.isFinite(refreshExpiresAt) || refreshExpiresAt <= now()) {
        throw new Error("provider_refresh_expired");
      }
      const grantedScopes = Array.isArray(material.granted_scopes)
        ? material.granted_scopes
        : [];
      if (!grantedScopes.includes(requiredScope)
        || grantedScopes.some((scope) => !allowedScopes.has(scope))) {
        throw new Error("invalid_encrypted_tokens");
      }
      const refreshed = await refreshToken({
        config,
        refresh: bundle,
        maximumScopes: grantedScopes,
        fetcher,
        now,
      });
      if (refreshed.open_id !== material.provider_account_id) {
        throw new Error("provider_identity_mismatch");
      }
      bundle = refreshed;
      const encrypted = await encryptTokenBundle(
        config.encryptionKey,
        ownerID,
        material.provider_account_id,
        refreshed,
      );
      const stored = await rpc(config, fetcher, "replace_tiktok_disconnect_credentials", {
        p_creator_user_id: ownerID,
        p_connection_id: connectionID,
        p_encrypted_tokens: encrypted.encrypted_tokens,
        p_nonce: encrypted.nonce,
        p_access_expires_at: refreshed.access_expires_at,
        p_refresh_expires_at: refreshed.refresh_expires_at,
        p_granted_scopes: refreshed.scopes,
      });
      if (stored !== true) throw new Error("tiktok_connection_unavailable");
    }
    await revokeToken({ config, accessToken: bundle.access_token, fetcher });
  } catch {
    return rpc(config, fetcher, "finish_tiktok_disconnect", {
      p_creator_user_id: ownerID,
      p_connection_id: connectionID,
      p_revoked: false,
    });
  }
  return rpc(config, fetcher, "finish_tiktok_disconnect", {
    p_creator_user_id: ownerID,
    p_connection_id: connectionID,
    p_revoked: true,
  });
}

export function createTikTokConnectionHandler({
  env,
  fetcher = fetch,
  now = () => Date.now(),
}) {
  return async function handleTikTokConnection(request) {
    const config = tiktokConfiguration(env);
    const origin = request.headers.get("origin");
    const url = new URL(request.url);
    const externalFunctionPath = config.functionURI ? new URL(config.functionURI).pathname : null;
    // Supabase's Edge Runtime exposes the function-relative URL path, while local
    // function serving and direct handler calls may retain the /functions/v1 prefix.
    const functionPath = externalFunctionPath?.replace(/^\/functions\/v1(?=\/)/, "") ?? null;
    const requestPath = url.pathname.replace(/^\/functions\/v1(?=\/)/, "");
    if (functionPath && requestPath !== functionPath) {
      return errorResponse(request, config, "not_found", 404);
    }
    if (request.method === "OPTIONS") {
      if (!origin || !config.allowedWebOrigins.includes(origin)) {
        return errorResponse(request, config, "origin_not_allowed", 403);
      }
      return new Response(null, {
        status: 204,
        headers: responseHeaders(origin, config),
      });
    }
    if (request.method === "GET") {
      if (!config.webConfigured || !config.baseConfigured) {
        return errorResponse(request, config, "provider_not_configured", 503, { cors: false });
      }
      const callback = parseCallbackQuery(url);
      if (!callback) return callbackFailurePage();
      const stateHash = await hashState(callback.state);
      let claimed;
      try {
        claimed = await rpc(config, fetcher, "claim_tiktok_oauth_attempt", {
          p_state_hash: stateHash,
          p_completion_surface: "web",
          p_expected_creator_user_id: null,
        });
      } catch {
        return redirectResponse(completionURL(config, "failed"));
      }
      if (!Array.isArray(claimed) || claimed.length !== 1
        || claimed[0].completion_surface !== "web"
        || typeof claimed[0].creator_user_id !== "string") {
        return redirectResponse(completionURL(config, "failed"));
      }
      const requestedScopes = await rpc(config, fetcher, "get_tiktok_oauth_attempt_scopes", {
        p_state_hash: stateHash,
      }).catch(() => null);
      const performance = Array.isArray(requestedScopes) && requestedScopes.includes("video.list");
      if (callback.providerError) {
        await rpc(config, fetcher, "fail_tiktok_oauth_attempt", {
          p_state_hash: stateHash,
          p_failure_code: "provider_denied",
        }).catch(() => null);
        return redirectResponse(completionURL(config, "cancelled", performance));
      }
      try {
        await completeClaimedAttempt({
          config,
          stateHash,
          ownerID: claimed[0].creator_user_id,
          surface: "web",
          code: callback.code,
          fetcher,
        });
        return redirectResponse(completionURL(config, "connected", performance));
      } catch {
        return redirectResponse(completionURL(config, "failed", performance));
      }
    }
    if (request.method !== "POST") {
      return errorResponse(request, config, "method_not_allowed", 405);
    }
    if (origin && !trustedRequestOrigin(request, config)) {
      return errorResponse(request, config, "origin_not_allowed", 403);
    }
    if (!config.backendConfigured) return errorResponse(request, config, "provider_not_configured", 503);
    const parsed = await readRequestJSON(request);
    if (!parsed.ok) return errorResponse(request, config, parsed.code, parsed.status);
    const action = parseBody(parsed.value);
    if (!action) return errorResponse(request, config, "invalid_request", 400);
    if (action.action === "start_performance" && !config.performanceConfigured) {
      return errorResponse(request, config, "provider_scope_not_configured", 503);
    }
    if (["start", "start_performance", "complete"].includes(action.action) && !config.baseConfigured) {
      return errorResponse(request, config, "provider_not_configured", 503);
    }
    const ownerID = await authenticatedUser(request, config, fetcher);
    if (!ownerID) return errorResponse(request, config, "auth_required", 401);

    if (["start", "start_performance"].includes(action.action)) {
      if (!config.baseConfigured) return errorResponse(request, config, "provider_not_configured", 503);
      if (action.surface === "ios" && !config.iosConfigured) {
        return errorResponse(request, config, "provider_not_configured", 503);
      }
      if (action.surface === "web" && !config.webConfigured) {
        return errorResponse(request, config, "provider_not_configured", 503);
      }
      const state = randomState();
      const stateHash = await hashState(state);
      const performance = action.action === "start_performance";
      const requestedScopes = performance ? performanceScopes : [requiredScope];
      try {
        const expiresAt = await rpc(config, fetcher, performance
          ? "create_tiktok_performance_oauth_attempt" : "create_tiktok_oauth_attempt", {
          p_state_hash: stateHash,
          p_creator_user_id: ownerID,
          p_completion_surface: action.surface,
          ...(performance ? { p_target_connection_id: action.targetConnectionID } : {}),
        });
        if (typeof expiresAt !== "string") {
          return errorResponse(request, config, "tiktok_connection_unavailable", 503);
        }
        if (action.surface === "ios") {
          return jsonResponse(request, config, {
            ok: true,
            state,
            expires_at: expiresAt,
            client_key: config.clientKey,
            redirect_uri: config.iosRedirectURI,
            scopes: requestedScopes,
            ...(performance ? { target_connection_id: action.targetConnectionID } : {}),
          }, 200);
        }
        return jsonResponse(request, config, {
          ok: true,
          state,
          expires_at: expiresAt,
          authorization_url: authorizeURL(config, state, requestedScopes),
        }, 200);
      } catch (error) {
        const [code, status] = sqlErrorCode(error);
        return errorResponse(request, config, code, status);
      }
    }

    if (action.action === "complete") {
      if (!config.baseConfigured) return errorResponse(request, config, "provider_not_configured", 503);
      if (!config.iosConfigured) {
        return errorResponse(request, config, "provider_not_configured", 503);
      }
      const stateHash = await hashState(action.state);
      let claimed;
      try {
        claimed = await rpc(config, fetcher, "claim_tiktok_oauth_attempt", {
          p_state_hash: stateHash,
          p_completion_surface: "ios",
          p_expected_creator_user_id: ownerID,
        });
      } catch {
        return errorResponse(request, config, "tiktok_connection_unavailable", 503);
      }
      if (!Array.isArray(claimed) || claimed.length !== 1
        || claimed[0].completion_surface !== "ios"
        || claimed[0].creator_user_id !== ownerID) {
        return errorResponse(request, config, "authorization_expired", 410);
      }
      try {
        const connection = await completeClaimedAttempt({
          config,
          stateHash,
          ownerID,
          surface: "ios",
          code: action.code,
          codeVerifier: action.code_verifier,
          fetcher,
          now,
        });
        return jsonResponse(request, config, { ok: true, connection }, 200);
      } catch (error) {
        if (error instanceof Error && error.message.includes("tiktok_identity_already_linked")) {
          return errorResponse(request, config, "account_already_linked", 409);
        }
        if (error instanceof Error && error.message.includes("tiktok_revocation_pending")) {
          return errorResponse(request, config, "revocation_pending", 409);
        }
        if (error instanceof Error && error.message.includes("tiktok_performance_account_mismatch")) {
          return errorResponse(request, config, "performance_account_mismatch", 409);
        }
        return errorResponse(request, config, "authorization_failed", 502);
      }
    }

    if (action.action === "cancel") {
      const stateHash = await hashState(action.state);
      try {
        const cancelled = await rpc(config, fetcher, "cancel_tiktok_oauth_attempt", {
          p_state_hash: stateHash,
          p_creator_user_id: ownerID,
        });
        return jsonResponse(request, config, { ok: true, cancelled: cancelled === true }, 200);
      } catch {
        return errorResponse(request, config, "tiktok_connection_unavailable", 503);
      }
    }

    try {
      const result = await disconnectConnection({
        config,
        ownerID,
        connectionID: action.connection_id,
        fetcher,
        now,
      });
      if (!result || result.id !== action.connection_id) {
        return errorResponse(request, config, "connection_unavailable", 404);
      }
      const pending = result.provider_revocation === "pending";
      return jsonResponse(request, config, {
        ok: true,
        connection: {
          id: result.id,
          state: result.state,
        },
        provider_revocation: result.provider_revocation,
      }, pending ? 202 : 200);
    } catch (error) {
      const [code, status] = sqlErrorCode(error);
      return errorResponse(request, config, code, status);
    }
  };
}

export const tiktokConnectionInternals = {
  tiktokConfiguration,
  parseBody,
  parseCallbackQuery,
  parseTokenResponse,
  authorizeURL,
  hashState,
  encryptTokenBundle,
  decryptTokenBundle,
  normalizeProviderScopes,
  refreshToken,
  rpc,
  authenticatedUser,
  performanceScopes,
  allowedScopes,
};
