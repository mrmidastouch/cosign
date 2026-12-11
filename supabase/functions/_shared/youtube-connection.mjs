const authorizeEndpoint = "https://accounts.google.com/o/oauth2/v2/auth";
const tokenEndpoint = "https://oauth2.googleapis.com/token";
const revokeEndpoint = "https://oauth2.googleapis.com/revoke";
const channelEndpoint = "https://www.googleapis.com/youtube/v3/channels";
const youtubeReadOnlyScope = "https://www.googleapis.com/auth/youtube.readonly";
const requiredScopes = [
  youtubeReadOnlyScope,
  "https://www.googleapis.com/auth/yt-analytics.readonly",
];
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const statePattern = /^[A-Za-z0-9_-]{43}$/;
const channelIDPattern = /^[A-Za-z0-9_-]{1,64}$/;
const maxBodyBytes = 8192;

function envValue(env, name) {
  const value = env[name];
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

function configuration(env) {
  const supabaseURLValue = envValue(env, "SUPABASE_URL");
  const publicKey = envValue(env, "SUPABASE_PUBLISHABLE_KEY")
    ?? envValue(env, "SUPABASE_ANON_KEY");
  const serviceRoleKey = envValue(env, "SUPABASE_SERVICE_ROLE_KEY");
  const clientID = envValue(env, "COSIGN_YOUTUBE_CLIENT_ID");
  const clientSecret = envValue(env, "COSIGN_YOUTUBE_CLIENT_SECRET");
  const encryptionKey = decodeBase64(envValue(env, "COSIGN_YOUTUBE_TOKEN_ENCRYPTION_KEY"));
  const callbackScheme = envValue(env, "COSIGN_YOUTUBE_IOS_CALLBACK_SCHEME");
  const allowedWebOrigins = (envValue(env, "COSIGN_YOUTUBE_ALLOWED_WEB_ORIGINS") ?? "")
    .split(",").map((origin) => parseOrigin(origin.trim())).filter(Boolean);
  let supabaseURL = null;
  let functionURI = null;
  let redirectURI = null;
  try {
    const parsed = new URL(supabaseURLValue ?? "");
    const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(parsed.hostname);
    if ((parsed.protocol === "https:" || (loopback && parsed.protocol === "http:"))
      && !parsed.username && !parsed.password && (parsed.pathname === "/" || parsed.pathname === "")
      && !parsed.search && !parsed.hash) {
      supabaseURL = parsed.origin;
      functionURI = `${supabaseURL}/functions/v1/youtube-connection`;
      const configuredRedirect = new URL(envValue(env, "COSIGN_YOUTUBE_REDIRECT_URI") ?? "");
      if (configuredRedirect.protocol === "https:" && !configuredRedirect.username
        && !configuredRedirect.password && !configuredRedirect.search && !configuredRedirect.hash
        && configuredRedirect.href === `${functionURI}/callback`) {
        redirectURI = configuredRedirect.href;
      }
    }
  } catch {
    // Keep OAuth disabled until Supabase and the registered Google callback match.
  }
  const validClientID = typeof clientID === "string" && clientID.endsWith(".apps.googleusercontent.com")
    && clientID.length <= 256;
  const validCallbackScheme = typeof callbackScheme === "string"
    && /^[A-Za-z0-9.-]{3,255}$/.test(callbackScheme)
    && callbackScheme === "com.join-cosign.ios";
  const enabled = envValue(env, "COSIGN_YOUTUBE_ENABLED") === "true";
  const backendConfigured = Boolean(supabaseURL && publicKey && serviceRoleKey);
  const credentialsConfigured = Boolean(validClientID && clientSecret
    && encryptionKey?.byteLength === 32 && redirectURI && validCallbackScheme);
  return {
    supabaseURL, publicKey, serviceRoleKey, clientID: validClientID ? clientID : null,
    clientSecret, encryptionKey, callbackScheme: validCallbackScheme ? callbackScheme : null,
    redirectURI, functionURI, allowedWebOrigins, enabled,
    configured: Boolean(enabled && backendConfigured && credentialsConfigured),
    credentialsConfigured: Boolean(backendConfigured && credentialsConfigured),
    backendConfigured,
  };
}

function jsonResponse(request, config, status, body) {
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

function callbackPage() {
  return new Response(
    "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><meta name=\"referrer\" content=\"no-referrer\"><title>Cosign YouTube connection</title><body><main><h1>Connection could not be completed</h1><p>Return to Cosign and try connecting YouTube again.</p></main></body></html>",
    { status: 400, headers: new Headers({
      "Cache-Control": "private, no-store",
      "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
      "Content-Type": "text/html; charset=utf-8",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
    }) },
  );
}

function redirectToApp(config, state, result) {
  const url = new URL(`${config.callbackScheme}://youtube-connection`);
  url.searchParams.set("state", state);
  url.searchParams.set("result", result);
  return new Response(null, { status: 303, headers: new Headers({
    "Cache-Control": "private, no-store", "Location": url.href,
    "Referrer-Policy": "no-referrer", "X-Content-Type-Options": "nosniff",
  }) });
}

function redirectForAttempt(config, attempt, state, result) {
  if (attempt?.completion_surface !== "web") return redirectToApp(config, state, result);
  const origin = attempt.completion_web_origin;
  if (typeof origin !== "string" || !config.allowedWebOrigins.includes(origin)) return callbackPage();
  const destination = new URL("/app/creator/office/performance", origin);
  destination.searchParams.set("youtube_result", result);
  destination.searchParams.set("youtube_state", state);
  return new Response(null, { status: 303, headers: new Headers({
    "Cache-Control": "private, no-store", "Location": destination.href,
    "Referrer-Policy": "no-referrer", "X-Content-Type-Options": "nosniff",
  }) });
}

async function readJSON(request) {
  const reader = request.body?.getReader();
  if (!reader) return null;
  const chunks = [];
  let length = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      length += value.byteLength;
      if (length > maxBodyBytes) return null;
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

function sha256Hex(value) {
  return crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))
    .then((digest) => [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join(""));
}

function randomState() {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return encodeBase64URL(bytes);
}

async function codeChallenge(verifier) {
  return encodeBase64URL(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier))));
}

async function authenticatedUser(request, config, fetcher) {
  const authorization = request.headers.get("authorization");
  if (!authorization?.startsWith("Bearer ") || !config.publicKey) return null;
  try {
    const response = await fetcher(`${config.supabaseURL}/auth/v1/user`, {
      headers: { apikey: config.publicKey, authorization },
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) return null;
    const payload = await response.json();
    return typeof payload?.id === "string" && uuidPattern.test(payload.id) ? payload.id : null;
  } catch {
    return null;
  }
}

async function rpc(config, fetcher, name, parameters) {
  const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: config.serviceRoleKey,
      authorization: `Bearer ${config.serviceRoleKey}`,
      "content-type": "application/json",
    },
    body: JSON.stringify(parameters),
    signal: AbortSignal.timeout(10_000),
  });
  const payload = await response.json().catch(() => null);
  if (!response.ok) {
    const error = new Error("database_request_failed");
    error.code = payload?.code;
    throw error;
  }
  return payload;
}

async function userRPC(config, fetcher, request, name, parameters) {
  const authorization = request.headers.get("authorization");
  const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: config.publicKey,
      authorization,
      "content-type": "application/json",
    },
    body: JSON.stringify(parameters),
    signal: AbortSignal.timeout(10_000),
  });
  const payload = await response.json().catch(() => null);
  if (!response.ok) throw new Error("database_request_failed");
  return payload;
}

async function tokenRequest(fetcher, form) {
  const response = await fetcher(tokenEndpoint, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: form,
    signal: AbortSignal.timeout(12_000),
  });
  const payload = await response.json().catch(() => null);
  if (!response.ok || !payload || typeof payload !== "object" || Array.isArray(payload)
      || typeof payload.access_token !== "string" || payload.token_type?.toLowerCase() !== "bearer"
      || !Number.isSafeInteger(payload.expires_in) || payload.expires_in < 60
      || payload.expires_in > 86_400) throw new Error("token_exchange_failed");
  return payload;
}

function parseGrantedScopes(value) {
  if (typeof value !== "string") return null;
  const scopes = [...new Set(value.split(/\s+/).filter(Boolean))].sort();
  const expected = [...requiredScopes].sort();
  return scopes.length === expected.length && expected.every((scope, index) => scopes[index] === scope)
    ? scopes : null;
}

function sanitizeChannelName(value) {
  if (typeof value !== "string") return null;
  const cleaned = value.replace(/[\u0000-\u001f\u007f]/g, " ").trim().replace(/\s+/g, " ");
  return cleaned.length > 0 && cleaned.length <= 120 ? cleaned : null;
}

async function fetchChannels({ accessToken, fetcher }) {
  const channels = [];
  const seen = new Set();
  let pageToken = null;
  // Keep pagination bounded. Google normally returns a small list of owned
  // channels; this cap avoids unbounded callback work for unusual accounts.
  for (let page = 0; page < 4; page += 1) {
    const url = new URL(channelEndpoint);
    url.searchParams.set("part", "id,snippet");
    url.searchParams.set("mine", "true");
    url.searchParams.set("maxResults", "50");
    if (pageToken) url.searchParams.set("pageToken", pageToken);
    const response = await fetcher(url, {
      headers: { authorization: `Bearer ${accessToken}` },
      signal: AbortSignal.timeout(12_000),
    });
    const payload = await response.json().catch(() => null);
    if (!response.ok || !Array.isArray(payload?.items)) throw new Error("identity_unavailable");
    for (const channel of payload.items) {
      if (!channel || typeof channel.id !== "string"
          || !channelIDPattern.test(channel.id) || !channel.snippet
          || typeof channel.snippet !== "object" || seen.has(channel.id)) {
        throw new Error("identity_unavailable");
      }
      const handle = typeof channel.snippet.customUrl === "string"
        ? sanitizeChannelName(channel.snippet.customUrl) : null;
      const displayName = handle ?? sanitizeChannelName(channel.snippet.title);
      if (!displayName) throw new Error("identity_unavailable");
      seen.add(channel.id);
      channels.push({ channelID: channel.id, displayName });
      if (channels.length > 200) throw new Error("too_many_channels");
    }
    if (!payload.nextPageToken) break;
    if (typeof payload.nextPageToken !== "string" || payload.nextPageToken.length > 2048
        || page === 3) throw new Error("too_many_channels");
    pageToken = payload.nextPageToken;
  }
  if (!channels.length) throw new Error("channel_required");
  return channels.sort((left, right) => left.displayName.localeCompare(right.displayName)
    || left.channelID.localeCompare(right.channelID));
}

async function encryptTokenBundle(config, ownerID, channelID, tokenBundle) {
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const key = await crypto.subtle.importKey("raw", config.encryptionKey, "AES-GCM", false, ["encrypt"]);
  const additionalData = new TextEncoder().encode(`youtube|${ownerID}|${channelID}`);
  const plaintext = new TextEncoder().encode(JSON.stringify(tokenBundle));
  const ciphertext = await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce, additionalData }, key, plaintext);
  return { encrypted_tokens: encodeBase64URL(new Uint8Array(ciphertext)), nonce: encodeBase64URL(nonce) };
}

async function decryptTokenBundle(config, ownerID, channelID, encrypted, nonceValue) {
  const ciphertext = decodeBase64URL(encrypted);
  const nonce = decodeBase64URL(nonceValue);
  if (!ciphertext || !nonce || nonce.byteLength !== 12) throw new Error("invalid_encrypted_tokens");
  const key = await crypto.subtle.importKey("raw", config.encryptionKey, "AES-GCM", false, ["decrypt"]);
  const additionalData = new TextEncoder().encode(`youtube|${ownerID}|${channelID}`);
  const plaintext = await crypto.subtle.decrypt({ name: "AES-GCM", iv: nonce, additionalData }, key, ciphertext);
  const value = JSON.parse(new TextDecoder().decode(plaintext));
  if (!value || typeof value.access_token !== "string" || typeof value.refresh_token !== "string"
      || !Array.isArray(value.granted_scopes) || !value.granted_scopes.includes(youtubeReadOnlyScope)
      || !value.granted_scopes.every((scope) => requiredScopes.includes(scope))) {
    throw new Error("invalid_encrypted_tokens");
  }
  return value;
}

async function encryptPendingTokenBundle(config, ownerID, stateHashValue, tokenBundle) {
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const key = await crypto.subtle.importKey("raw", config.encryptionKey, "AES-GCM", false, ["encrypt"]);
  const additionalData = new TextEncoder().encode(`youtube-selection|${ownerID}|${stateHashValue}`);
  const plaintext = new TextEncoder().encode(JSON.stringify(tokenBundle));
  const ciphertext = await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce, additionalData }, key, plaintext);
  return { encrypted_tokens: encodeBase64URL(new Uint8Array(ciphertext)), nonce: encodeBase64URL(nonce) };
}

async function decryptPendingTokenBundle(config, ownerID, stateHashValue, encrypted, nonceValue) {
  const ciphertext = decodeBase64URL(encrypted);
  const nonce = decodeBase64URL(nonceValue);
  if (!ciphertext || !nonce || nonce.byteLength !== 12) throw new Error("invalid_encrypted_tokens");
  const key = await crypto.subtle.importKey("raw", config.encryptionKey, "AES-GCM", false, ["decrypt"]);
  const additionalData = new TextEncoder().encode(`youtube-selection|${ownerID}|${stateHashValue}`);
  const plaintext = await crypto.subtle.decrypt({ name: "AES-GCM", iv: nonce, additionalData }, key, ciphertext);
  const value = JSON.parse(new TextDecoder().decode(plaintext));
  if (!value || typeof value.access_token !== "string" || typeof value.refresh_token !== "string"
      || !Array.isArray(value.granted_scopes)
      || !requiredScopes.every((scope) => value.granted_scopes.includes(scope))) {
    throw new Error("invalid_encrypted_tokens");
  }
  return value;
}

function stateHash(state) {
  return sha256Hex(state);
}

async function authorizeURL(config, state, verifier) {
  const url = new URL(authorizeEndpoint);
  url.searchParams.set("client_id", config.clientID);
  url.searchParams.set("redirect_uri", config.redirectURI);
  url.searchParams.set("response_type", "code");
  url.searchParams.set("scope", requiredScopes.join(" "));
  url.searchParams.set("state", state);
  url.searchParams.set("code_challenge", await codeChallenge(verifier));
  url.searchParams.set("code_challenge_method", "S256");
  url.searchParams.set("access_type", "offline");
  // Channel linking is a separate Google authorization from Cosign sign-in.
  // Always let the Creator choose the Google account that owns the channel.
  url.searchParams.set("prompt", "consent select_account");
  // Do not combine unrelated scopes previously granted to this OAuth client.
  url.searchParams.set("include_granted_scopes", "false");
  return url;
}

function validateBody(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  if (value.action === "start" && Object.keys(value).length === 1) return { action: "start" };
  if (value.action === "start_campaign_post" && Object.keys(value).length === 2
      && typeof value.deal_id === "string" && uuidPattern.test(value.deal_id)) {
    return { action: "start_campaign_post", dealID: value.deal_id };
  }
  if (value.action === "start_reconnect" && Object.keys(value).length === 2
      && typeof value.connection_id === "string" && uuidPattern.test(value.connection_id)) {
    return { action: "start_reconnect", connectionID: value.connection_id };
  }
  if (value.action === "start" && value.surface === "web" && Object.keys(value).length === 2) {
    return { action: "start", surface: "web" };
  }
  if (value.action === "complete" && Object.keys(value).length === 2
      && typeof value.state === "string" && statePattern.test(value.state)) return { action: "complete", state: value.state };
  if (value.action === "list_channels" && Object.keys(value).length === 2
      && typeof value.state === "string" && statePattern.test(value.state)) {
    return { action: "list_channels", state: value.state };
  }
  if (["select_channel", "selection_receipt"].includes(value.action) && Object.keys(value).length === 3
      && typeof value.state === "string" && statePattern.test(value.state)
      && typeof value.channel_id === "string" && channelIDPattern.test(value.channel_id)) {
    return { action: value.action, state: value.state, channelID: value.channel_id };
  }
  if (value.action === "cancel" && Object.keys(value).length === 2
      && typeof value.state === "string" && statePattern.test(value.state)) return { action: "cancel", state: value.state };
  if (value.action === "disconnect" && Object.keys(value).length === 2
      && typeof value.connection_id === "string" && uuidPattern.test(value.connection_id)) {
    return { action: "disconnect", connectionID: value.connection_id };
  }
  return null;
}

function callbackQuery(url) {
  const keys = [...url.searchParams.keys()];
  const allowedKeys = ["state", "code", "error", "scope", "authuser", "prompt", "iss"];
  if (keys.some((key) => !allowedKeys.includes(key))
      || new Set(keys).size !== keys.length) return null;
  const authuser = url.searchParams.get("authuser");
  const prompt = url.searchParams.get("prompt");
  const issuer = url.searchParams.get("iss");
  if (authuser != null && !/^\d{1,2}$/.test(authuser)) return null;
  if (prompt != null && !/^(?:consent|select_account|none)(?:\s+(?:consent|select_account|none))*$/.test(prompt)) {
    return null;
  }
  if (issuer != null && issuer !== "https://accounts.google.com") return null;
  const state = url.searchParams.get("state");
  if (!state || !statePattern.test(state)) return null;
  const code = url.searchParams.get("code");
  const error = url.searchParams.get("error");
  if (code && (code.length > 4096 || error) || !code && !error) return null;
  return { state, code, error };
}

function rejectCallback(reason) {
  console.warn("youtube_callback_rejected", { reason });
  return callbackPage();
}

async function callback(request, config, fetcher, now) {
  const url = new URL(request.url);
  const expectedPath = config.functionURI
    ? `${new URL(config.functionURI).pathname}/callback` : null;
  const runtimePath = expectedPath?.startsWith("/functions/v1/")
    ? expectedPath.slice("/functions/v1".length) : null;
  const routeMatches = Boolean(expectedPath
    && (url.pathname === expectedPath || url.pathname === runtimePath));
  console.warn("youtube_callback_preflight", {
    methodIsGet: request.method === "GET",
    routeMatches,
    actualPath: url.pathname,
    expectedPath,
    configured: Boolean(config.configured),
  });
  if (!config.functionURI || request.method !== "GET" || !routeMatches) {
    return rejectCallback("route_mismatch");
  }
  const values = callbackQuery(url);
  console.warn("youtube_callback_query", { valid: Boolean(values) });
  if (!values) return rejectCallback("query_invalid");
  if (!config.configured) return rejectCallback("not_configured");
  const digest = await stateHash(values.state);
  let attempt;
  let refreshToken = null;
  try {
    attempt = await rpc(config, fetcher, "claim_youtube_oauth_attempt", { p_state_hash: digest });
  } catch {
    return rejectCallback("attempt_claim_failed");
  }
  console.warn("youtube_callback_attempt_claimed", { available: Boolean(attempt) });
  if (!attempt) return rejectCallback("attempt_unavailable");
  if (!attempt || typeof attempt.creator_user_id !== "string"
      || typeof attempt.code_verifier !== "string" || typeof attempt.redirect_uri !== "string"
      || attempt.redirect_uri !== config.redirectURI
      || (attempt.expected_channel_id != null
        && (typeof attempt.expected_channel_id !== "string"
          || !channelIDPattern.test(attempt.expected_channel_id)))
      || (attempt.reconnect_connection_id != null
        && (typeof attempt.reconnect_connection_id !== "string"
          || !uuidPattern.test(attempt.reconnect_connection_id) || attempt.expected_channel_id == null))) {
    return rejectCallback("attempt_invalid");
  }
  if (attempt.completion_surface === "web"
      && (typeof attempt.completion_web_origin !== "string"
        || !config.allowedWebOrigins.includes(attempt.completion_web_origin))) {
    return rejectCallback("web_origin_invalid");
  }
  if (values.error) {
    await rpc(config, fetcher, "fail_youtube_oauth_attempt", {
      p_state_hash: digest,
      p_failure_code: values.error === "access_denied" ? "provider_denied" : "token_exchange_failed",
    }).catch(() => null);
    return redirectForAttempt(
      config, attempt, values.state, values.error === "access_denied" ? "cancelled" : "failed",
    );
  }
  try {
    const form = new URLSearchParams({
      code: values.code,
      client_id: config.clientID,
      client_secret: config.clientSecret,
      redirect_uri: attempt.redirect_uri,
      grant_type: "authorization_code",
      code_verifier: attempt.code_verifier,
    });
    const token = await tokenRequest(fetcher, form);
    refreshToken = token.refresh_token;
    const grantedScopes = parseGrantedScopes(token.scope);
    if (!grantedScopes || typeof token.refresh_token !== "string" || token.refresh_token.length > 4096) {
      throw new Error("scope_unavailable");
    }
    const channels = await fetchChannels({ accessToken: token.access_token, fetcher });
    let identity;
    if (attempt.expected_channel_id != null) {
      identity = channels.find((channel) => channel.channelID === attempt.expected_channel_id);
      if (!identity) throw new Error("expected_channel_unavailable");
    } else if (channels.length > 1) {
      const pending = await encryptPendingTokenBundle(
        config, attempt.creator_user_id, digest, {
          access_token: token.access_token,
          refresh_token: token.refresh_token,
          granted_scopes: grantedScopes,
        },
      );
      const saved = await rpc(config, fetcher, "save_youtube_oauth_channel_selection", {
        p_state_hash: digest,
        p_channel_options: channels.map(({ channelID, displayName }) => ({
          channel_id: channelID,
          display_name: displayName,
        })),
        p_encrypted_tokens: pending.encrypted_tokens,
        p_nonce: pending.nonce,
        p_access_expires_at: new Date(now() + token.expires_in * 1000).toISOString(),
        p_granted_scopes: grantedScopes,
      });
      if (saved !== true) throw new Error("channel_selection_store_failed");
      return redirectForAttempt(config, attempt, values.state, "multiple_channels");
    } else {
      identity = channels[0];
    }
    const encrypted = await encryptTokenBundle(config, attempt.creator_user_id, identity.channelID, {
      access_token: token.access_token,
      refresh_token: token.refresh_token,
      granted_scopes: grantedScopes,
    });
    const connection = await rpc(config, fetcher, "store_youtube_oauth_connection", {
      p_state_hash: digest,
      p_channel_id: identity.channelID,
      p_display_name: identity.displayName,
      p_encrypted_tokens: encrypted.encrypted_tokens,
      p_nonce: encrypted.nonce,
      p_access_expires_at: new Date(now() + token.expires_in * 1000).toISOString(),
      p_granted_scopes: grantedScopes,
    });
    if (!connection || connection.platform !== "youtube" || typeof connection.id !== "string"
        || (attempt.reconnect_connection_id != null && connection.id !== attempt.reconnect_connection_id)) {
      throw new Error("connection_store_failed");
    }
    return redirectForAttempt(config, attempt, values.state, "connected");
  } catch (error) {
    const multipleChannels = error?.message === "multiple_channels";
    const selectionStoreFailed = error?.message === "channel_selection_store_failed";
    const expectedChannelUnavailable = error?.message === "expected_channel_unavailable";
    const channelRequired = error?.message === "channel_required";
    if (attempt.reconnect_connection_id == null
        && (multipleChannels || selectionStoreFailed || expectedChannelUnavailable || channelRequired)
        && typeof refreshToken === "string" && refreshToken.length <= 4096) {
      // No usable channel selection was stored, so revoke the unused grant.
      await fetcher(revokeEndpoint, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ token: refreshToken }),
        signal: AbortSignal.timeout(10_000),
      }).catch(() => null);
    }
    const code = error?.message === "scope_unavailable" ? "scope_unavailable"
      : error?.message === "identity_unavailable" || error?.message === "too_many_channels"
        || channelRequired
        || multipleChannels || expectedChannelUnavailable ? "identity_unavailable"
      : error?.message === "token_exchange_failed" ? "token_exchange_failed"
      : "connection_store_failed";
    await rpc(config, fetcher, "fail_youtube_oauth_attempt", {
      p_state_hash: digest, p_failure_code: code,
    }).catch(() => null);
    return redirectForAttempt(
      config, attempt, values.state,
      attempt.completion_surface === "web" ? "failed"
        : multipleChannels ? "multiple_channels"
        : expectedChannelUnavailable || (channelRequired && attempt.expected_channel_id != null)
          ? "selected_channel_unavailable"
        : channelRequired ? "channel_required" : "failed",
    );
  }
}

async function start(request, config, fetcher, ownerID, surface = "ios", webOrigin = null,
  campaignDealID = null, reconnectConnectionID = null) {
  if (surface === "web" && (!webOrigin || !config.allowedWebOrigins.includes(webOrigin))) {
    return jsonResponse(request, config, 403, { error: "origin_not_allowed" });
  }
  const state = randomState();
  const verifier = randomState();
  const functionName = reconnectConnectionID ? "create_youtube_reconnect_oauth_attempt"
    : campaignDealID ? "create_youtube_campaign_post_oauth_attempt"
    : surface === "web" ? "create_youtube_web_oauth_attempt" : "create_youtube_oauth_attempt";
  const attemptParameters = {
    p_state_hash: await stateHash(state),
    p_creator_user_id: ownerID,
    p_code_verifier: verifier,
    p_redirect_uri: config.redirectURI,
    ...(campaignDealID ? { p_deal_id: campaignDealID } : {}),
    ...(reconnectConnectionID ? { p_connection_id: reconnectConnectionID } : {}),
  };
  const expiresAt = await rpc(config, fetcher, functionName, surface === "web"
    ? { ...attemptParameters, p_web_origin: webOrigin }
    : attemptParameters);
  const authorizationURL = await authorizeURL(config, state, verifier);
  const expectedParams = {
    client_id: config.clientID,
    redirect_uri: config.redirectURI,
    response_type: "code",
    scope: requiredScopes.join(" "),
    state,
    code_challenge_method: "S256",
    access_type: "offline",
    prompt: "consent select_account",
    include_granted_scopes: "false",
  };
  if (Object.entries(expectedParams).some(([key, value]) => authorizationURL.searchParams.get(key) !== value)
      || authorizationURL.searchParams.get("code_challenge") !== await codeChallenge(verifier)) {
    return jsonResponse(request, config, 503, { error: "provider_not_configured" });
  }
  return jsonResponse(request, config, 200, {
    ok: true, state, expires_at: expiresAt, authorization_url: authorizationURL.href,
    completion_surface: surface,
    ...(surface === "ios" ? { callback_scheme: config.callbackScheme } : {}),
    scopes: requiredScopes,
  });
}

async function revokePendingSelection(config, fetcher, material) {
  if (!material || typeof material.creator_user_id !== "string"
      || typeof material.state_hash !== "string"
      || typeof material.encrypted_tokens !== "string" || typeof material.nonce !== "string") return false;
  try {
    const bundle = await decryptPendingTokenBundle(
      config, material.creator_user_id, material.state_hash,
      material.encrypted_tokens, material.nonce,
    );
    const response = await fetcher(revokeEndpoint, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ token: bundle.refresh_token }),
      signal: AbortSignal.timeout(10_000),
    });
    return response.ok;
  } catch {
    return false;
  }
}

async function listChannelOptions(request, config, fetcher, ownerID, state) {
  const digest = await stateHash(state);
  let result;
  try {
    result = await userRPC(config, fetcher, request, "get_youtube_oauth_channel_options", {
      p_state_hash: digest,
      p_creator_user_id: ownerID,
    });
  } catch {
    return jsonResponse(request, config, 503, { error: "channel_options_unavailable" });
  }
  if (result?.status === "expired") {
    const material = await rpc(config, fetcher, "cancel_youtube_oauth_channel_selection", {
      p_state_hash: digest, p_creator_user_id: ownerID,
    }).catch(() => null);
    await revokePendingSelection(config, fetcher, material);
    return jsonResponse(request, config, 410, { error: "channel_selection_expired" });
  }
  const channels = result?.channels;
  if (!Array.isArray(channels) || channels.length < 2 || channels.length > 200
      || channels.some((channel) => !channel || typeof channel.channel_id !== "string"
        || !channelIDPattern.test(channel.channel_id)
        || typeof channel.display_name !== "string"
        || !sanitizeChannelName(channel.display_name))) {
    return jsonResponse(request, config, 409, { error: "channel_selection_unavailable" });
  }
  return jsonResponse(request, config, 200, { ok: true, channels });
}

async function cancelAndRevokePendingSelection(config, fetcher, digest, ownerID) {
  const material = await rpc(config, fetcher, "cancel_youtube_oauth_channel_selection", {
    p_state_hash: digest, p_creator_user_id: ownerID,
  }).catch(() => null);
  if (material?.ok === true && material.encrypted_tokens) {
    await revokePendingSelection(config, fetcher, material);
  }
  return material;
}

// Completion is scoped to the owner and attempt. Check the channel separately
// on the server so a choice from another tab cannot satisfy this exact retry.
async function exactSelectionCompletion(request, config, fetcher, ownerID, digest, channelID) {
  const completed = await userRPC(config, fetcher, request, "get_youtube_oauth_completion", {
    p_state_hash: digest, p_creator_user_id: ownerID,
  });
  if (!completed || completed.platform !== "youtube" || typeof completed.id !== "string"
      || !uuidPattern.test(completed.id)
      || !["connected", "sync_pending", "healthy", "permission_limited"].includes(completed.state)
      || !completed.ownership_verified_at) return { kind: "unavailable" };
  const material = await rpc(config, fetcher, "get_youtube_disconnect_material", {
    p_creator_user_id: ownerID, p_connection_id: completed.id,
  });
  if (typeof material?.channel_id !== "string") return { kind: "unavailable" };
  return material.channel_id === channelID ? { kind: "matched", connection: completed } : { kind: "mismatch" };
}

async function selectYouTubeChannel(request, config, fetcher, ownerID, state, channelID, now) {
  const digest = await stateHash(state);
  let material;
  try {
    material = await rpc(config, fetcher, "get_youtube_oauth_channel_selection_material", {
      p_state_hash: digest,
      p_creator_user_id: ownerID,
      p_channel_id: channelID,
    });
  } catch {
    return jsonResponse(request, config, 503, { error: "channel_selection_unavailable" });
  }
  if (!material || material.creator_user_id !== ownerID || material.state_hash !== digest
      || material.channel_id !== channelID || typeof material.display_name !== "string"
      || !sanitizeChannelName(material.display_name)
      || typeof material.encrypted_tokens !== "string" || typeof material.nonce !== "string"
      || typeof material.access_expires_at !== "string" || !Array.isArray(material.granted_scopes)) {
    // A missing candidate is normally a client error. If the five-minute
    // selection expired, clear the encrypted handoff and revoke its grant.
    const options = await userRPC(config, fetcher, request, "get_youtube_oauth_channel_options", {
      p_state_hash: digest, p_creator_user_id: ownerID,
    }).catch(() => null);
    if (options?.status === "expired") {
      await cancelAndRevokePendingSelection(config, fetcher, digest, ownerID);
      return jsonResponse(request, config, 410, { error: "channel_selection_expired" });
    }
    return jsonResponse(request, config, 409, { error: "channel_selection_unavailable" });
  }
  try {
    const scopes = parseGrantedScopes(material.granted_scopes.join(" "));
    const expiresAt = Date.parse(material.access_expires_at);
    if (!scopes || !Number.isFinite(expiresAt) || expiresAt <= now()) {
      throw new Error("selection_expired");
    }
    const bundle = await decryptPendingTokenBundle(
      config, ownerID, digest, material.encrypted_tokens, material.nonce,
    );
    if (parseGrantedScopes(bundle.granted_scopes.join(" "))?.join(" ") !== scopes.join(" ")) {
      throw new Error("invalid_encrypted_tokens");
    }
    const encrypted = await encryptTokenBundle(config, ownerID, channelID, bundle);
    const connection = await rpc(config, fetcher, "store_youtube_oauth_connection", {
      p_state_hash: digest,
      p_channel_id: channelID,
      p_display_name: material.display_name,
      p_encrypted_tokens: encrypted.encrypted_tokens,
      p_nonce: encrypted.nonce,
      p_access_expires_at: material.access_expires_at,
      p_granted_scopes: scopes,
    });
    if (!connection || connection.platform !== "youtube" || typeof connection.id !== "string") {
      throw new Error("connection_store_failed");
    }
    return jsonResponse(request, config, 200, { ok: true, connection });
  } catch (error) {
    // A provider or database timeout can happen after the transaction commits.
    // Check the owner-scoped completion record before treating it as a failure.
    const completed = await exactSelectionCompletion(request, config, fetcher, ownerID, digest, channelID)
      .catch(() => null);
    if (completed?.kind === "matched") {
      return jsonResponse(request, config, 200, { ok: true, connection: completed.connection });
    }
    if (completed?.kind === "mismatch") {
      return jsonResponse(request, config, 409, { error: "selection_mismatch" });
    }
    // Cancellation atomically returns revocation material only while the
    // attempt is still pending; a completed connection can never be revoked
    // by this recovery path.
    await cancelAndRevokePendingSelection(config, fetcher, digest, ownerID);
    return jsonResponse(request, config,
      error?.message === "selection_expired" ? 410 : 503,
      { error: error?.message === "selection_expired" ? "channel_selection_expired" : "connection_unavailable" });
  }
}

async function disconnect(request, config, fetcher, ownerID, connectionID) {
  let material;
  try {
    material = await rpc(config, fetcher, "get_youtube_disconnect_material", {
      p_creator_user_id: ownerID, p_connection_id: connectionID,
    });
  } catch {
    return jsonResponse(request, config, 503, { error: "disconnect_unavailable" });
  }
  if (!material || typeof material.channel_id !== "string") {
    return jsonResponse(request, config, 404, { error: "connection_unavailable" });
  }
  let revoked = false;
  try {
    const bundle = await decryptTokenBundle(
      config, ownerID, material.channel_id, material.encrypted_tokens, material.nonce,
    );
    const response = await fetcher(revokeEndpoint, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ token: bundle.refresh_token }),
      signal: AbortSignal.timeout(10_000),
    });
    revoked = response.ok;
  } catch {
    // Always remove local credentials and snapshots; Google account settings
    // remain available to revoke access manually if provider revocation fails.
  }
  const finished = await rpc(config, fetcher, "finish_youtube_disconnect", {
    p_creator_user_id: ownerID, p_connection_id: connectionID,
  }).catch(() => false);
  if (finished !== true) return jsonResponse(request, config, 503, { error: "disconnect_unavailable" });
  return jsonResponse(request, config, 200, {
    ok: true,
    connection: { id: connectionID, state: "disconnected" },
    provider_revocation: revoked ? "revoked" : "manual",
  });
}

export function createYouTubeConnectionHandler({ env, fetcher = fetch, now = () => Date.now() }) {
  const config = configuration(env);
  return async function handle(request) {
    const url = new URL(request.url);
    const origin = request.headers.get("origin");
    if (request.method === "OPTIONS") {
      if (!origin || !config.allowedWebOrigins.includes(origin)) {
        return jsonResponse(request, config, 403, { error: "origin_not_allowed" });
      }
      return jsonResponse(request, config, 204, {});
    }
    if (url.pathname.endsWith("/callback")) return callback(request, config, fetcher, now);
    if (origin && !config.allowedWebOrigins.includes(origin)) {
      return jsonResponse(request, config, 403, { error: "origin_not_allowed" });
    }
    if (request.method !== "POST") return jsonResponse(request, config, 405, { error: "method_not_allowed" });
    const body = validateBody(await readJSON(request));
    if (!body) return jsonResponse(request, config, 400, { error: "invalid_request" });
    if (body.action !== "disconnect" && !config.configured) {
      return jsonResponse(request, config, 503, { error: "provider_not_configured" });
    }
    if (body.action === "disconnect" && !config.backendConfigured) {
      return jsonResponse(request, config, 503, { error: "disconnect_unavailable" });
    }
    const ownerID = await authenticatedUser(request, config, fetcher);
    if (!ownerID) return jsonResponse(request, config, 401, { error: "auth_required" });
    if (["start", "start_campaign_post", "start_reconnect"].includes(body.action)) {
      const origin = request.headers.get("origin");
      if (body.action === "start" && body.surface === "web"
          && (!origin || !config.allowedWebOrigins.includes(origin))) {
        return jsonResponse(request, config, 403, { error: "origin_not_allowed" });
      }
      try {
        return await start(
          request, config, fetcher, ownerID, body.surface ?? "ios", origin,
          body.action === "start_campaign_post" ? body.dealID : null,
          body.action === "start_reconnect" ? body.connectionID : null,
        );
      }
      catch (error) {
        if (body.action === "start_reconnect" && error?.code === "42501") {
          return jsonResponse(request, config, 409, { error: "reconnect_unavailable" });
        }
        return jsonResponse(request, config, 503, {
          error: error?.code === "54000" ? "rate_limited" : "provider_unavailable",
        });
      }
    }
    if (body.action === "complete") {
      let connection;
      try {
        connection = await userRPC(config, fetcher, request, "get_youtube_oauth_completion", {
          p_state_hash: await stateHash(body.state), p_creator_user_id: ownerID,
        });
      } catch {
        return jsonResponse(request, config, 503, { error: "connection_unavailable" });
      }
      if (!connection || connection.platform !== "youtube" || typeof connection.id !== "string"
          || !["connected", "sync_pending", "healthy", "permission_limited"].includes(connection.state)
          || !connection.ownership_verified_at) {
        return jsonResponse(request, config, 409, { error: "connection_unavailable" });
      }
      return jsonResponse(request, config, 200, { ok: true, connection });
    }
    if (body.action === "list_channels") {
      return await listChannelOptions(request, config, fetcher, ownerID, body.state);
    }
    if (body.action === "select_channel") {
      return await selectYouTubeChannel(
        request, config, fetcher, ownerID, body.state, body.channelID, now,
      );
    }
    if (body.action === "selection_receipt") {
      try {
        const result = await exactSelectionCompletion(request, config, fetcher, ownerID,
          await stateHash(body.state), body.channelID);
        return result.kind === "matched" ? jsonResponse(request, config, 200, { ok: true, connection: result.connection })
          : jsonResponse(request, config, 409, { error: result.kind === "mismatch" ? "selection_mismatch" : "selection_unavailable" });
      } catch {
        return jsonResponse(request, config, 503, { error: "selection_unavailable" });
      }
    }
    if (body.action === "cancel") {
      const digest = await stateHash(body.state);
      const selection = await cancelAndRevokePendingSelection(config, fetcher, digest, ownerID);
      const cancelled = await rpc(config, fetcher, "cancel_youtube_oauth_attempt", {
        p_state_hash: digest, p_creator_user_id: ownerID,
      }).catch(() => false);
      const didCancel = cancelled === true || selection?.ok === true;
      return jsonResponse(request, config, didCancel ? 200 : 409, { ok: didCancel });
    }
    return disconnect(request, config, fetcher, ownerID, body.connectionID);
  };
}

export const youtubeConnectionInternals = {
  requiredScopes,
  configuration,
  randomState,
  codeChallenge,
  parseGrantedScopes,
  validateBody,
  callbackQuery,
  encryptTokenBundle,
  decryptTokenBundle,
  fetchChannels,
  encryptPendingTokenBundle,
  decryptPendingTokenBundle,
};
