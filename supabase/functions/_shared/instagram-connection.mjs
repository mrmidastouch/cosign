const authorizationEndpoint = "https://www.facebook.com/dialog/oauth";
const graphBase = "https://graph.facebook.com/v27.0";
const requiredScopes = ["instagram_basic"];
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const statePattern = /^[A-Za-z0-9_-]{43}$/;
const instagramIDPattern = /^[0-9]{1,32}$/;
const usernamePattern = /^[A-Za-z0-9._]{1,30}$/;
const metaConfigurationIDPattern = /^[0-9]{5,32}$/;
const maxBodyBytes = 8192;
const maximumAttemptLifetimeMs = 10 * 60 * 1000;

function envValue(env, name) {
  const value = env[name];
  return typeof value === "string" && value.trim() ? value.trim() : null;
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

function decodeBase64(value) {
  if (typeof value !== "string"
    || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(value)) {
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

function instagramConfiguration(env) {
  const featureEnabled = envValue(env, "COSIGN_INSTAGRAM_ENABLED") === "true";
  const advancedAccessApproved = envValue(env, "COSIGN_INSTAGRAM_ADVANCED_ACCESS_APPROVED") === "true";
  const standardAccessTestApproved =
    envValue(env, "COSIGN_INSTAGRAM_STANDARD_ACCESS_TEST_APPROVED") === "true";
  const appID = envValue(env, "COSIGN_INSTAGRAM_APP_ID");
  const appSecret = envValue(env, "COSIGN_INSTAGRAM_APP_SECRET");
  const configID = envValue(env, "COSIGN_INSTAGRAM_CONFIG_ID");
  const callbackScheme = envValue(env, "COSIGN_INSTAGRAM_IOS_CALLBACK_SCHEME");
  const tokenEncryptionKey = decodeBase64(envValue(env, "COSIGN_INSTAGRAM_TOKEN_ENCRYPTION_KEY"));
  const supabaseURLValue = envValue(env, "SUPABASE_URL");
  const publicKey = configuredKey(env, [
    "SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_PUBLISHABLE_KEY", "SUPABASE_ANON_KEY",
  ]);
  const serviceRoleKey = configuredKey(env, [
    "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY",
  ]);
  const allowedWebOrigins = (envValue(env, "COSIGN_INSTAGRAM_ALLOWED_WEB_ORIGINS") ?? "")
    .split(",")
    .map((value) => parseOrigin(value.trim(), { allowLoopback: true }))
    .filter((value) => value !== null);

  let supabaseURL = null;
  let functionURI = null;
  try {
    const parsed = new URL(supabaseURLValue ?? "");
    const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(parsed.hostname);
    const validOrigin = parsed.protocol === "https:" || (loopback && parsed.protocol === "http:");
    if (validOrigin && !parsed.username && !parsed.password && parsed.pathname === "/"
      && !parsed.search && !parsed.hash) {
      supabaseURL = parsed.origin;
      functionURI = new URL("/functions/v1/instagram-connection", supabaseURL).href;
    }
  } catch {
    // Keep the provider unavailable until the trusted project URL is configured.
  }

  const backendConfigured = Boolean(supabaseURL && publicKey && serviceRoleKey);
  const validAppID = Boolean(appID && metaConfigurationIDPattern.test(appID));
  const validCallbackScheme = Boolean(
    callbackScheme
      && /^[A-Za-z][A-Za-z0-9+.-]{2,127}$/.test(callbackScheme)
      && callbackScheme.includes(".")
      && !callbackScheme.toLowerCase().startsWith("com.example.")
      && !callbackScheme.toUpperCase().startsWith("UNCONFIGURED")
  );
  const tokenHandlingConfigured = Boolean(
    validAppID && appSecret && tokenEncryptionKey?.byteLength === 32
  );
  const rawRedirect = envValue(env, "COSIGN_INSTAGRAM_REDIRECT_URI");
  let redirectURI = null;
  try {
    const parsed = new URL(rawRedirect ?? "");
    if (parsed.protocol === "https:" && !parsed.username && !parsed.password
      && !parsed.search && !parsed.hash && parsed.href === `${functionURI}/callback`) {
      redirectURI = parsed.href;
    }
  } catch {
    // Keep redirect handling disabled when it is not a pinned HTTPS callback.
  }

  const baseConfigured = featureEnabled && (advancedAccessApproved || standardAccessTestApproved)
    && backendConfigured
    && tokenHandlingConfigured && Boolean(redirectURI)
    && Boolean(configID && metaConfigurationIDPattern.test(configID));
  let webCompletionURL = null;
  try {
    const parsed = new URL(envValue(env, "COSIGN_INSTAGRAM_WEB_COMPLETION_URL") ?? "");
    const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(parsed.hostname);
    const validOrigin = parsed.protocol === "https:" || (loopback && parsed.protocol === "http:");
    if (validOrigin && !parsed.username && !parsed.password
      && parsed.pathname === "/app/creator/profile/accounts" && !parsed.search && !parsed.hash
      && allowedWebOrigins.includes(parsed.origin)) {
      webCompletionURL = parsed.href;
    }
  } catch {
    // Keep web OAuth unavailable until an exact, allowed completion URL is configured.
  }
  return {
    featureEnabled,
    advancedAccessApproved,
    standardAccessTestApproved,
    appID: validAppID ? appID : null,
    appSecret,
    configID,
    callbackScheme: validCallbackScheme ? callbackScheme : null,
    tokenEncryptionKey,
    supabaseURL,
    functionURI,
    redirectURI,
    webCompletionURL,
    allowedWebOrigins,
    publicKey,
    serviceRoleKey,
    backendConfigured,
    tokenHandlingConfigured,
    callbackConfigured: Boolean(validCallbackScheme),
    baseConfigured,
    iosConfigured: baseConfigured && validCallbackScheme,
    webConfigured: baseConfigured && Boolean(webCompletionURL),
    deauthorizationConfigured: Boolean(backendConfigured && validAppID && appSecret),
    dataDeletionConfigured: Boolean(backendConfigured && validAppID && appSecret),
  };
}

function responseHeaders() {
  return new Headers({
    "Cache-Control": "private, no-store",
    "Content-Type": "application/json; charset=utf-8",
    "Referrer-Policy": "no-referrer",
    "Vary": "Origin",
    "X-Content-Type-Options": "nosniff",
  });
}

function jsonResponse(body, status) {
  return new Response(JSON.stringify(body), { status, headers: responseHeaders() });
}

function errorResponse(error, status = 400) {
  return jsonResponse({ error }, status);
}

function redirectResponse(location, status = 303) {
  return new Response(null, {
    status,
    headers: new Headers({
      "Cache-Control": "private, no-store",
      "Location": location,
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
    }),
  });
}

function callbackFailurePage(status = 400) {
  return new Response(
    "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><meta name=\"referrer\" content=\"no-referrer\"><title>Cosign account connection</title><body><main><h1>Connection could not be completed</h1><p>Return to Cosign and try connecting Instagram again.</p></main></body></html>",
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

async function readBoundedText(request) {
  const contentLength = Number(request.headers.get("content-length") ?? "0");
  if (!Number.isFinite(contentLength) || contentLength > maxBodyBytes) {
    return { ok: false, status: 413 };
  }
  if (!request.body) return { ok: false, status: 400 };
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
        return { ok: false, status: 413 };
      }
      chunks.push(value);
    }
  } catch {
    return { ok: false, status: 400 };
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return { ok: true, value: new TextDecoder().decode(bytes) };
}

function parseBody(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null;
  const keys = Object.keys(value);
  if (value.action === "start" && keys.length === 2
    && ["action", "surface"].every((key) => keys.includes(key))
    && ["ios", "web"].includes(value.surface)) {
    return { action: "start", surface: value.surface };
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

function randomState() {
  return encodeBase64URL(crypto.getRandomValues(new Uint8Array(32)));
}

function randomStateForSurface(surface) {
  const marker = surface === "web" ? "w" : "i";
  return `${marker}${randomState().slice(1)}`;
}

async function hashState(rawState) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(rawState));
  return [...new Uint8Array(digest)].map((value) => value.toString(16).padStart(2, "0")).join("");
}

function authorizationURL(config, state) {
  const url = new URL(authorizationEndpoint);
  url.searchParams.set("client_id", config.appID);
  url.searchParams.set("config_id", config.configID);
  url.searchParams.set("redirect_uri", config.redirectURI);
  url.searchParams.set("response_type", "code");
  url.searchParams.set("state", state);
  return url.href;
}

async function encryptTokenBundle(keyBytes, ownerID, providerAccountID, tokenBundle) {
  const key = await crypto.subtle.importKey("raw", keyBytes, "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const additionalData = new TextEncoder().encode(
    `cosign:instagram:v1:${ownerID}:${providerAccountID}`
  );
  const ciphertext = await crypto.subtle.encrypt({
    name: "AES-GCM", iv, additionalData, tagLength: 128,
  }, key, new TextEncoder().encode(JSON.stringify(tokenBundle)));
  return {
    encrypted_tokens: encodeBase64URL(new Uint8Array(ciphertext)),
    nonce: encodeBase64URL(iv),
  };
}

function providerID(value) {
  return typeof value === "string" && instagramIDPattern.test(value) ? value : null;
}

function safeUsername(value) {
  return typeof value === "string" && usernamePattern.test(value) ? value : null;
}

async function readProviderJSON(response) {
  if (!response.ok) throw new Error("instagram_provider_request_failed");
  const payload = await response.json().catch(() => null);
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    throw new Error("instagram_provider_response_invalid");
  }
  if (payload.error || payload.error_type) throw new Error("instagram_provider_rejected");
  return payload;
}

function parseUnifiedToken(payload, now = () => Date.now()) {
  const accessToken = payload?.access_token;
  const expiresIn = payload?.expires_in;
  if (typeof accessToken !== "string" || accessToken.length < 20 || accessToken.length > 8192
    || !Number.isSafeInteger(expiresIn) || expiresIn < 60
    || expiresIn > 100 * 365 * 24 * 60 * 60) {
    throw new Error("instagram_unified_token_response_invalid");
  }
  return {
    access_token: accessToken,
    expires_at: new Date(now() + expiresIn * 1000).toISOString(),
  };
}

async function exchangeCode({ config, code, fetcher, now }) {
  const url = new URL(`${graphBase}/oauth/access_token`);
  url.searchParams.set("client_id", config.appID);
  url.searchParams.set("client_secret", config.appSecret);
  url.searchParams.set("redirect_uri", config.redirectURI);
  url.searchParams.set("code", code);
  const response = await fetcher(url.href, {
    headers: { "Cache-Control": "no-cache" },
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  return parseUnifiedToken(await readProviderJSON(response), now);
}

async function getGraphJSON(fetcher, path, token) {
  const url = new URL(`${graphBase}${path}`);
  url.searchParams.set("access_token", token.access_token);
  const response = await fetcher(url.href, {
    headers: { "Cache-Control": "no-cache" },
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  return readProviderJSON(response);
}

async function fetchAssignedAccounts({ token, fetcher }) {
  const identity = await getGraphJSON(fetcher, "/me?fields=id,client_business_id", token);
  const integrationUserID = providerID(identity?.id);
  const clientBusinessID = providerID(identity?.client_business_id);
  if (!integrationUserID || !clientBusinessID) throw new Error("instagram_identity_mismatch");
  const assigned = await getGraphJSON(
    fetcher,
    "/me/assigned_instagram_accounts?fields=id,username&limit=100",
    token,
  );
  if (!Array.isArray(assigned?.data) || assigned.data.length < 1 || assigned.data.length > 100) {
    throw new Error("instagram_identity_response_invalid");
  }
  const accounts = assigned.data.map((account) => ({
    provider_account_id: providerID(account?.id),
    display_handle: safeUsername(account?.username),
  }));
  if (accounts.some((account) => !account.provider_account_id || !account.display_handle)
    || new Set(accounts.map((account) => account.provider_account_id)).size !== accounts.length) {
    throw new Error("instagram_identity_mismatch");
  }
  return { integration_user_id: integrationUserID, client_business_id: clientBusinessID, accounts };
}

async function rpc(config, fetcher, name, parameters) {
  const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: config.serviceRoleKey,
      Authorization: `Bearer ${config.serviceRoleKey}`,
      "Content-Type": "application/json",
      "Content-Profile": "public",
      "Accept-Profile": "public",
    },
    body: JSON.stringify(parameters),
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  if (!response.ok) {
    const payload = await response.json().catch(() => ({}));
    const message = typeof payload.message === "string" ? payload.message : "";
    throw new Error(message || "instagram_backend_unavailable");
  }
  return response.json().catch(() => null);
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

function parseCallbackQuery(url) {
  const allowed = new Set(["code", "state", "error", "error_reason", "error_description"]);
  for (const key of url.searchParams.keys()) {
    if (!allowed.has(key) || url.searchParams.getAll(key).length !== 1) return null;
  }
  const state = url.searchParams.get("state");
  const code = url.searchParams.get("code");
  const providerError = url.searchParams.get("error");
  if (!state || !statePattern.test(state)
    || code !== null && (code.length === 0 || code.length > 4096)
    || providerError !== null && providerError.length > 128
    || (code !== null) === (providerError !== null)) return null;
  return { state, code, providerError };
}

function recoverableCallbackState(url) {
  const values = url.searchParams.getAll("state");
  if (values.length !== 1 || !statePattern.test(values[0])) return null;
  return values[0];
}

async function failPendingCallback(config, state, fetcher) {
  await rpc(config, fetcher, "fail_instagram_oauth_claim_attempt", {
    p_state_hash: await hashState(state),
  }).catch(() => null);
}

async function failClaimedCallback(config, state, fetcher) {
  const stateHash = await hashState(state);
  let claimed;
  try {
    claimed = await rpc(config, fetcher, "claim_instagram_oauth_attempt", {
      p_state_hash: stateHash,
    });
  } catch {
    // A lost claim response is ambiguous: another callback may own processing.
    // The pending-only failure RPC cannot disturb a claim that already won.
    await failPendingCallback(config, state, fetcher);
    return false;
  }
  // Only the request that receives the single-use claim receipt may fail it.
  // An empty response means another callback may already be processing it.
  if (!Array.isArray(claimed) || claimed.length !== 1) {
    await failPendingCallback(config, state, fetcher);
    return false;
  }
  // Claim is a one-way pending -> processing transition. If the callback is
  // malformed, close that transition with a fixed, non-sensitive failure.
  return await rpc(config, fetcher, "fail_instagram_oauth_attempt", {
    p_state_hash: stateHash,
    p_failure_code: "token_exchange_failed",
  }).then(() => true, () => false);
}

function callbackAppURL(config, state, result) {
  const url = new URL(`${config.callbackScheme}://instagram-connection`);
  url.searchParams.set("state", state);
  url.searchParams.set("result", result);
  return url.href;
}

function callbackWebURL(config, result) {
  const url = new URL(config.webCompletionURL);
  url.searchParams.set("provider", "instagram");
  url.searchParams.set("result", result);
  return url.href;
}

function callbackFailureURL(config, state, result) {
  if (state.startsWith("w") && config.webCompletionURL) return callbackWebURL(config, result);
  if (!config.callbackScheme) return null;
  return callbackAppURL(config, state, result);
}

async function completeClaimedAttempt({
  config,
  stateHash,
  ownerID,
  code,
  fetcher,
  now,
  onFailure = () => {},
}) {
  let failure = "token_exchange_failed";
  try {
    const token = await exchangeCode({ config, code, fetcher, now });
    failure = "identity_verification_failed";
    const identity = await fetchAssignedAccounts({ token, fetcher });
    const encryptedAccounts = await Promise.all(identity.accounts.map(async (account) => {
      const encrypted = await encryptTokenBundle(
        config.tokenEncryptionKey, ownerID, account.provider_account_id, {
          access_token: token.access_token,
          app_scoped_user_id: identity.integration_user_id,
          client_business_id: identity.client_business_id,
          config_id: config.configID,
          scopes: requiredScopes,
        },
      );
      return { ...account, ...encrypted };
    }));
    failure = "connection_store_failed";
    const connections = await rpc(config, fetcher, "store_instagram_unified_oauth_connections", {
      p_state_hash: stateHash,
      p_client_business_id: identity.client_business_id,
      p_integration_user_id: identity.integration_user_id,
      p_config_id: config.configID,
      p_accounts: encryptedAccounts,
      p_access_expires_at: token.expires_at,
      p_granted_scopes: requiredScopes,
    });
    if (!Array.isArray(connections) || connections.length !== identity.accounts.length
      || connections.some((connection) => typeof connection?.id !== "string"
        || connection.platform !== "instagram" || connection.state !== "connected")) {
      throw new Error("instagram_connection_store_failed");
    }
    return connections;
  } catch (error) {
    const message = error instanceof Error ? error.message : "";
    const code = message.includes("instagram_identity_already_linked")
      ? "identity_already_linked"
      : message.includes("instagram_oauth_attempt_unavailable")
        ? "attempt_unavailable"
        : failure;
    onFailure(code);
    await rpc(config, fetcher, "fail_instagram_oauth_attempt", {
      p_state_hash: stateHash,
      p_failure_code: code,
    }).catch(() => null);
    throw error;
  }
}

function decodeSignedRequest(value) {
  if (typeof value !== "string" || value.length > 8192) return null;
  const parts = value.split(".");
  if (parts.length !== 2) return null;
  const signature = decodeBase64URL(parts[0]);
  const payloadBytes = decodeBase64URL(parts[1]);
  if (!signature || signature.byteLength !== 32 || !payloadBytes || payloadBytes.byteLength > 4096) {
    return null;
  }
  try {
    const payload = JSON.parse(new TextDecoder().decode(payloadBytes));
    if (!payload || typeof payload !== "object" || Array.isArray(payload)
      || payload.algorithm !== "HMAC-SHA256" || !providerID(payload.user_id)) return null;
    return { signature, encodedPayload: parts[1], payload };
  } catch {
    return null;
  }
}

async function verifySignedRequest(config, signedRequest) {
  const parsed = decodeSignedRequest(signedRequest);
  if (!parsed) return null;
  const key = await crypto.subtle.importKey(
    "raw", new TextEncoder().encode(config.appSecret),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
  );
  const expected = new Uint8Array(await crypto.subtle.sign(
    "HMAC", key, new TextEncoder().encode(parsed.encodedPayload),
  ));
  if (expected.byteLength !== parsed.signature.byteLength) return null;
  let mismatch = 0;
  for (let index = 0; index < expected.byteLength; index += 1) {
    mismatch |= expected[index] ^ parsed.signature[index];
  }
  return mismatch === 0 ? parsed.payload : null;
}

async function handleDeauthorization(request, config, fetcher) {
  if (!config.deauthorizationConfigured) return errorResponse("provider_not_configured", 503);
  if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase()
    !== "application/x-www-form-urlencoded") {
    return errorResponse("invalid_request", 415);
  }
  const body = await readBoundedText(request);
  if (!body.ok) return errorResponse("invalid_request", body.status);
  const parameters = new URLSearchParams(body.value);
  if ([...parameters.keys()].some((key) => key !== "signed_request")
    || parameters.getAll("signed_request").length !== 1) {
    return errorResponse("invalid_request", 400);
  }
  const signed = await verifySignedRequest(config, parameters.get("signed_request"));
  if (!signed) return errorResponse("invalid_provider_signature", 401);
  try {
    await rpc(config, fetcher, "revoke_instagram_oauth_connections", {
      p_callback_hash: await hashState(parameters.get("signed_request")),
      p_app_scoped_user_id: signed.user_id,
    });
    return jsonResponse({ ok: true }, 200);
  } catch {
    return errorResponse("instagram_connection_unavailable", 503);
  }
}

async function dataDeletionConfirmationCode(config, signedRequest) {
  const key = await crypto.subtle.importKey(
    "raw", new TextEncoder().encode(config.appSecret),
    { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
  );
  const digest = new Uint8Array(await crypto.subtle.sign(
    "HMAC", key,
    new TextEncoder().encode(`cosign:instagram:data-deletion:v1:${signedRequest}`),
  ));
  return [...digest].map((value) => value.toString(16).padStart(2, "0")).join("");
}

async function handleDataDeletion(request, config, fetcher) {
  if (!config.dataDeletionConfigured) return errorResponse("provider_not_configured", 503);
  if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase()
    !== "application/x-www-form-urlencoded") {
    return errorResponse("invalid_request", 415);
  }
  const body = await readBoundedText(request);
  if (!body.ok) return errorResponse("invalid_request", body.status);
  const parameters = new URLSearchParams(body.value);
  if ([...parameters.keys()].some((key) => key !== "signed_request")
    || parameters.getAll("signed_request").length !== 1) {
    return errorResponse("invalid_request", 400);
  }
  const rawSignedRequest = parameters.get("signed_request");
  const signed = await verifySignedRequest(config, rawSignedRequest);
  if (!signed) return errorResponse("invalid_provider_signature", 401);

  try {
    const confirmationCode = await dataDeletionConfirmationCode(config, rawSignedRequest);
    const confirmationCodeHash = await hashState(confirmationCode);
    await rpc(config, fetcher, "complete_instagram_data_deletion", {
      p_callback_hash: await hashState(rawSignedRequest),
      p_confirmation_code_hash: confirmationCodeHash,
      p_app_scoped_user_id: signed.user_id,
    });
    const statusURL = new URL(`${config.functionURI}/data-deletion/status`);
    statusURL.searchParams.set("confirmation_code", confirmationCode);
    return jsonResponse({
      url: statusURL.href,
      confirmation_code: confirmationCode,
    }, 200);
  } catch {
    return errorResponse("instagram_data_deletion_unavailable", 503);
  }
}

async function handleDataDeletionStatus(request, config, fetcher) {
  if (request.method !== "GET") return errorResponse("method_not_allowed", 405);
  if (!config.dataDeletionConfigured) return errorResponse("provider_not_configured", 503);
  const url = new URL(request.url);
  if ([...url.searchParams.keys()].some((key) => key !== "confirmation_code")
    || url.searchParams.getAll("confirmation_code").length !== 1) {
    return errorResponse("invalid_request", 400);
  }
  const confirmationCode = url.searchParams.get("confirmation_code");
  if (!confirmationCode || !/^[0-9a-f]{64}$/.test(confirmationCode)) {
    return errorResponse("invalid_request", 400);
  }
  try {
    const status = await rpc(config, fetcher, "get_instagram_data_deletion_status", {
      p_confirmation_code_hash: await hashState(confirmationCode),
    });
    if (status !== "completed") return errorResponse("status_not_found", 404);
    return new Response(
      "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>Instagram data deletion status</title></head><body><main><h1>Instagram data deletion</h1><p>The Instagram account data connected to Cosign has been removed.</p></main></body></html>",
      {
        status: 200,
        headers: new Headers({
          "Cache-Control": "private, no-store",
          "Content-Security-Policy": "default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
          "Content-Type": "text/html; charset=utf-8",
          "Referrer-Policy": "no-referrer",
          "X-Content-Type-Options": "nosniff",
          "X-Robots-Tag": "noindex, nofollow",
        }),
      },
    );
  } catch {
    return errorResponse("instagram_data_deletion_unavailable", 503);
  }
}

function sqlErrorCode(error) {
  const message = error instanceof Error ? error.message : "";
  if (message.includes("instagram_oauth_rate_limited")) return ["rate_limited", 429];
  if (message.includes("instagram_creator_required")) return ["creator_required", 403];
  if (message.includes("instagram_identity_already_linked")) return ["account_already_linked", 409];
  if (message.includes("instagram_oauth_attempt_unavailable")) return ["authorization_expired", 410];
  if (message.includes("instagram_connection_unavailable")) return ["connection_unavailable", 404];
  return ["instagram_connection_unavailable", 503];
}

export function createInstagramConnectionHandler({
  env,
  fetcher = fetch,
  now = () => Date.now(),
  onCallbackDiagnostic = (code) => console.warn("instagram_callback_failure", code),
}) {
  const callbackDiagnosticCodes = new Set([
    "callback_query_invalid",
    "claim_rpc_failed",
    "claim_unavailable",
    "completion_surface_unavailable",
    "provider_denied",
    "token_exchange_failed",
    "identity_verification_failed",
    "connection_store_failed",
    "identity_already_linked",
    "attempt_unavailable",
  ]);
  const reportCallbackDiagnostic = (code) => {
    if (!callbackDiagnosticCodes.has(code)) return;
    try {
      onCallbackDiagnostic(code);
    } catch {
      // Diagnostics must never change the OAuth callback outcome.
    }
  };
  const processRequest = async (request, config) => {
    const url = new URL(request.url);
    const externalBasePath = config.functionURI ? new URL(config.functionURI).pathname : null;
    // Supabase's Edge Runtime exposes the function-relative URL path, while local
    // function serving and direct handler calls may retain the /functions/v1 prefix.
    const basePath = externalBasePath?.replace(/^\/functions\/v1(?=\/)/, "") ?? null;
    const requestPath = url.pathname.replace(/^\/functions\/v1(?=\/)/, "");
    if (basePath && requestPath !== basePath
      && requestPath !== `${basePath}/callback`
      && requestPath !== `${basePath}/deauthorize`
      && requestPath !== `${basePath}/data-deletion`
      && requestPath !== `${basePath}/data-deletion/status`) {
      return errorResponse("not_found", 404);
    }
    if (requestPath === `${basePath}/callback` && request.method === "GET") {
      if (!config.iosConfigured && !config.webConfigured) {
        const state = recoverableCallbackState(url);
        if (!state) return callbackFailurePage(503);
        if (config.backendConfigured) await failClaimedCallback(config, state, fetcher);
        const location = callbackFailureURL(config, state, "failed");
        return location ? redirectResponse(location) : callbackFailurePage(503);
      }
      const callback = parseCallbackQuery(url);
      if (!callback) {
        reportCallbackDiagnostic("callback_query_invalid");
        const state = recoverableCallbackState(url);
        if (!state) return callbackFailurePage();
        await failClaimedCallback(config, state, fetcher);
        const location = callbackFailureURL(config, state, "failed");
        return location ? redirectResponse(location) : callbackFailurePage();
      }
      const stateHash = await hashState(callback.state);
      let claimed;
      try {
        claimed = await rpc(config, fetcher, "claim_instagram_oauth_attempt", {
          p_state_hash: stateHash,
        });
      } catch {
        reportCallbackDiagnostic("claim_rpc_failed");
        // The claim may have committed before its response was lost. Do not
        // fail it here: another callback may own the processing attempt.
        await failPendingCallback(config, callback.state, fetcher);
        const location = callbackFailureURL(config, callback.state, "failed");
        return location ? redirectResponse(location) : callbackFailurePage(503);
      }
      if (!Array.isArray(claimed) || claimed.length !== 1) {
        reportCallbackDiagnostic("claim_unavailable");
        await failPendingCallback(config, callback.state, fetcher);
        const location = callbackFailureURL(config, callback.state, "failed");
        return location ? redirectResponse(location) : callbackFailurePage(503);
      }
      if (!["ios", "web"].includes(claimed[0].completion_surface)
        || typeof claimed[0].creator_user_id !== "string"
        || (claimed[0].completion_surface === "ios" && !config.iosConfigured)
        || (claimed[0].completion_surface === "web" && !config.webConfigured)) {
        reportCallbackDiagnostic("completion_surface_unavailable");
        await rpc(config, fetcher, "fail_instagram_oauth_attempt", {
          p_state_hash: stateHash,
          p_failure_code: "token_exchange_failed",
        }).catch(() => null);
        const location = callbackFailureURL(config, callback.state, "failed");
        return location ? redirectResponse(location) : callbackFailurePage(503);
      }
      const completion = (result) => claimed[0].completion_surface === "web"
        ? callbackWebURL(config, result)
        : callbackAppURL(config, callback.state, result);
      if (callback.providerError) {
        reportCallbackDiagnostic("provider_denied");
        await rpc(config, fetcher, "fail_instagram_oauth_attempt", {
          p_state_hash: stateHash,
          p_failure_code: "provider_denied",
        }).catch(() => null);
        return redirectResponse(completion("cancelled"));
      }
      try {
        await completeClaimedAttempt({
          config,
          stateHash,
          ownerID: claimed[0].creator_user_id,
          code: callback.code,
          fetcher,
          now,
          onFailure: reportCallbackDiagnostic,
        });
        return redirectResponse(completion("connected"));
      } catch {
        return redirectResponse(completion("failed"));
      }
    }
    if (requestPath === `${basePath}/deauthorize` && request.method === "POST") {
      return handleDeauthorization(request, config, fetcher);
    }
    if (requestPath === `${basePath}/data-deletion` && request.method === "POST") {
      return handleDataDeletion(request, config, fetcher);
    }
    if (requestPath === `${basePath}/data-deletion/status`) {
      return handleDataDeletionStatus(request, config, fetcher);
    }
    if (request.method !== "POST") return errorResponse("method_not_allowed", 405);
    if (!config.backendConfigured) return errorResponse("provider_not_configured", 503);
    const parsed = await readRequestJSON(request);
    if (!parsed.ok) return errorResponse(parsed.code, parsed.status);
    const action = parseBody(parsed.value);
    if (!action) return errorResponse("invalid_request", 400);
    if (action.action === "start"
      && (action.surface === "ios" ? !config.iosConfigured : !config.webConfigured)) {
      return errorResponse("provider_not_configured", 503);
    }
    const ownerID = await authenticatedUser(request, config, fetcher);
    if (!ownerID) return errorResponse("auth_required", 401);

    if (action.action === "start") {
      const state = randomStateForSurface(action.surface);
      const stateHash = await hashState(state);
      try {
        const expiresAt = await rpc(config, fetcher,
          action.surface === "web"
            ? "create_instagram_oauth_attempt_for_surface"
            : "create_instagram_oauth_attempt", {
          p_state_hash: stateHash,
          p_creator_user_id: ownerID,
          ...(action.surface === "web" ? { p_completion_surface: "web" } : {}),
        });
        if (typeof expiresAt !== "string") return errorResponse("instagram_connection_unavailable", 503);
        return jsonResponse({
          ok: true,
          state,
          completion_surface: action.surface,
          expires_at: expiresAt,
          authorization_url: authorizationURL(config, state),
          ...(action.surface === "ios" ? { callback_scheme: config.callbackScheme } : {}),
        }, 200);
      } catch (error) {
        const [code, status] = sqlErrorCode(error);
        return errorResponse(code, status);
      }
    }

    if (action.action === "cancel") {
      try {
        const cancelled = await rpc(config, fetcher, "cancel_instagram_oauth_attempt", {
          p_state_hash: await hashState(action.state),
          p_creator_user_id: ownerID,
        });
        return jsonResponse({ ok: true, cancelled: cancelled === true }, 200);
      } catch {
        return errorResponse("instagram_connection_unavailable", 503);
      }
    }

    try {
      const disconnected = await rpc(config, fetcher, "disconnect_instagram_oauth_connection", {
        p_creator_user_id: ownerID,
        p_connection_id: action.connection_id,
      });
      if (!disconnected || disconnected.id !== action.connection_id) {
        return errorResponse("connection_unavailable", 404);
      }
      return jsonResponse({
        ok: true,
        connection: { id: disconnected.id, state: disconnected.state },
        provider_revocation: "user_action_required",
      }, 200);
    } catch (error) {
      const [code, status] = sqlErrorCode(error);
      return errorResponse(code, status);
    }
  };

  return async function handleInstagramConnection(request) {
    const config = instagramConfiguration(env);
    const origin = request.headers.get("origin");
    if (request.method === "OPTIONS") {
      if (!origin || !config.allowedWebOrigins.includes(origin)
        || request.headers.get("access-control-request-method")?.toUpperCase() !== "POST") {
        return errorResponse("origin_not_allowed", 403);
      }
      const requestedHeaders = (request.headers.get("access-control-request-headers") ?? "")
        .split(",").map((value) => value.trim().toLowerCase()).filter(Boolean);
      const allowedHeaders = new Set(["authorization", "apikey", "content-type", "x-client-info"]);
      if (requestedHeaders.some((header) => !allowedHeaders.has(header))) {
        return errorResponse("origin_not_allowed", 403);
      }
      return new Response(null, {
        status: 204,
        headers: new Headers({
          "Access-Control-Allow-Origin": origin,
          "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
          "Access-Control-Allow-Methods": "POST, OPTIONS",
          "Access-Control-Max-Age": "600",
          "Cache-Control": "private, no-store",
          "Vary": "Origin",
        }),
      });
    }
    if (origin && !config.allowedWebOrigins.includes(origin)) {
      return errorResponse("origin_not_allowed", 403);
    }
    const response = await processRequest(request, config);
    if (!origin) return response;
    const headers = new Headers(response.headers);
    headers.set("Access-Control-Allow-Origin", origin);
    headers.set("Access-Control-Allow-Headers", "authorization, apikey, content-type, x-client-info");
    headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
    headers.append("Vary", "Origin");
    return new Response(response.body, {
      status: response.status,
      statusText: response.statusText,
      headers,
    });
  };
}

export const instagramConnectionInternals = {
  instagramConfiguration,
  parseBody,
  parseCallbackQuery,
  parseUnifiedToken,
  fetchAssignedAccounts,
  authorizationURL,
  hashState,
  dataDeletionConfirmationCode,
  encryptTokenBundle,
  decodeSignedRequest,
  verifySignedRequest,
};
