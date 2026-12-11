const stagingSupabaseHost = "uezrfdruqotvwzlzglqi.supabase.co";
const stripeAccountsURL = "https://api.stripe.com/v1/accounts";
const stripeAccountLinksURL = "https://api.stripe.com/v1/account_links";
const maximumRequestBytes = 4 * 1024;
const accountIDPattern = /^acct_[A-Za-z0-9]+$/;
const uuidPattern = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const accountCreateKeyPattern = /^cosign_test_connect_[0-9a-f-]{36}$/;
const base64URLPattern = /^[A-Za-z0-9_-]+$/;
const tokenLifetimeSeconds = 30 * 60;

function envValue(env, key) {
  const value = env?.[key];
  return typeof value === "string" ? value.trim() : "";
}

function keyFromEnvironment(env, collectionName, legacyName) {
  const value = envValue(env, collectionName);
  if (value) {
    try {
      const parsed = JSON.parse(value);
      if (typeof parsed?.default === "string" && parsed.default.trim()) {
        return parsed.default.trim();
      }
    } catch {
      if (/^sb_(?:secret|publishable)_/.test(value)) return value;
    }
  }
  return envValue(env, legacyName);
}

export function stripeTestConnectTargetAllowed({ enabled, mode, backendEnvironment, supabaseURL }) {
  if (enabled !== "true" || mode !== "test" || backendEnvironment !== "staging"
      || typeof supabaseURL !== "string") return false;
  try {
    const parsed = new URL(supabaseURL);
    return parsed.protocol === "https:" && parsed.hostname === stagingSupabaseHost
      && !parsed.username && !parsed.password && !parsed.port
      && parsed.pathname === "/" && !parsed.search && !parsed.hash;
  } catch {
    return false;
  }
}

function jsonResponse(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Cache-Control": "no-store",
      "Content-Type": "application/json; charset=utf-8",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

function htmlResponse(status, title, detail, handoffID = null) {
  const escape = (value) => String(value).replace(/[&<>"']/g, (character) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;",
  })[character]);
  const walletLink = uuidPattern.test(handoffID ?? "")
    ? `<p><a href="com.join-cosign.ios://stripe-payout/setup-return?handoff_id=${encodeURIComponent(handoffID)}">Back to Wallet</a></p>`
    : "";
  return new Response(`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="referrer" content="no-referrer"><title>${escape(title)} · Cosign</title><main><h1>${escape(title)}</h1><p>${escape(detail)}</p><p>Return to the Cosign app and refresh your payout status.</p>${walletLink}</main></html>`, {
    status,
    headers: {
      "Cache-Control": "no-store",
      "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'",
      "Content-Type": "text/html; charset=utf-8",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
      "X-Frame-Options": "DENY",
    },
  });
}

function supabaseHeaders(key, bearer) {
  const headers = {
    apikey: key,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (bearer) headers.Authorization = `Bearer ${bearer}`;
  return headers;
}

function runtimeConfig(env) {
  const supabaseURL = envValue(env, "SUPABASE_URL");
  if (!stripeTestConnectTargetAllowed({
    enabled: envValue(env, "COSIGN_STRIPE_TEST_CONNECT_ENABLED"),
    mode: envValue(env, "COSIGN_STRIPE_TEST_CONNECT_MODE"),
    backendEnvironment: envValue(env, "COSIGN_BACKEND_ENV"),
    supabaseURL,
  })) return { disabled: true };

  const publishableKey = keyFromEnvironment(env, "SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
  const serviceKey = keyFromEnvironment(env, "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  const stripeSecret = envValue(env, "STRIPE_TEST_CONNECT_ONBOARDING_SECRET_KEY");
  const stateSecret = envValue(env, "COSIGN_STRIPE_CONNECT_LINK_STATE_SECRET");
  if (!publishableKey || !serviceKey
      || !/^(?:sk|rk)_test_[A-Za-z0-9_]{16,}$/.test(stripeSecret)
      || stateSecret.length < 32 || !/^[\x21-\x7e]+$/.test(stateSecret)) {
    return { configurationError: true };
  }
  const parsed = new URL(supabaseURL);
  return {
    supabaseURL: parsed.origin,
    functionsURL: `${parsed.origin}/functions/v1/stripe-test-connect-onboarding`,
    publishableKey,
    serviceKey,
    stripeSecret,
    stateSecret,
  };
}

function bearerToken(request) {
  const header = request.headers.get("authorization") ?? "";
  if (header.length > 8192) return null;
  return /^Bearer\s+([^\s]+)$/i.exec(header)?.[1] ?? null;
}

async function verifiedUser({ config, accessToken, fetcher }) {
  const response = await fetcher(`${config.supabaseURL}/auth/v1/user`, {
    method: "GET",
    headers: { apikey: config.publishableKey, Authorization: `Bearer ${accessToken}` },
    signal: AbortSignal.timeout(10_000),
  });
  const user = await response.json().catch(() => null);
  return response.ok && uuidPattern.test(user?.id ?? "") ? user.id : null;
}

async function callRPC({ config, name, body, fetcher, bearer }) {
  const useServiceRole = !bearer;
  const key = useServiceRole ? config.serviceKey : config.publishableKey;
  const auth = useServiceRole
    ? (key.startsWith("sb_secret_") ? null : key)
    : bearer;
  const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: supabaseHeaders(key, auth),
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(10_000),
  });
  const value = await response.json().catch(() => null);
  if (!response.ok) {
    const code = typeof value?.code === "string" && /^[A-Za-z0-9_.:-]{1,80}$/.test(value.code)
      ? value.code : undefined;
    console.error("Stripe Test Connect RPC failed", {
      rpc: name,
      status: response.status,
      code,
    });
    return null;
  }
  return value;
}

async function readRequestBody(request) {
  const length = request.headers.get("content-length");
  if (length !== null && Number.isFinite(Number(length)) && Number(length) > maximumRequestBytes) {
    return null;
  }
  let raw;
  try { raw = await request.text(); } catch { return null; }
  if (new TextEncoder().encode(raw).byteLength > maximumRequestBytes) return null;
  try {
    const body = JSON.parse(raw);
    if (!body || typeof body !== "object" || Array.isArray(body)
        || Object.keys(body).some((key) => key !== "action")
        || !["start", "status"].includes(body.action)) return null;
    return { action: body.action };
  } catch {
    return null;
  }
}

function validSetup(value) {
  return value && (value.stripe_account_id === null
      || (typeof value.stripe_account_id === "string" && accountIDPattern.test(value.stripe_account_id)))
    && typeof value.idempotency_key === "string"
    && accountCreateKeyPattern.test(value.idempotency_key)
    && typeof value.should_create === "boolean"
    && typeof value.creation_started_at === "string"
    && Number.isFinite(Date.parse(value.creation_started_at));
}

function accountStatus(account) {
  const currentlyDue = account?.requirements?.currently_due;
  if (!account || typeof account !== "object" || !accountIDPattern.test(account.id ?? "")
      || typeof account.details_submitted !== "boolean"
      || typeof account.payouts_enabled !== "boolean"
      || !Array.isArray(currentlyDue)
      || (account.capabilities?.transfers != null
        && typeof account.capabilities.transfers !== "string")) return null;
  const dueCount = Math.min(currentlyDue.length, 500);
  const transfersActive = account.capabilities?.transfers === "active";
  const state = account.payouts_enabled && transfersActive && dueCount === 0
    ? "verified"
    : account.details_submitted && dueCount === 0 ? "under_review"
      : account.details_submitted || dueCount > 0 ? "action_required" : "setup_started";
  return {
    state,
    details_submitted: account.details_submitted,
    payouts_enabled: account.payouts_enabled,
    transfers_active: transfersActive,
    currently_due_count: dueCount,
    last_checked_at: new Date().toISOString(),
  };
}

async function updateStatus({ config, userID, account, fetcher }) {
  const status = accountStatus(account);
  if (!status) return null;
  const result = await callRPC({
    config,
    name: "update_creator_stripe_test_connect_status",
    body: {
      p_creator_user_id: userID,
      p_stripe_account_id: account.id,
      p_details_submitted: status.details_submitted,
      p_payouts_enabled: status.payouts_enabled,
      p_transfers_active: status.transfers_active,
      p_currently_due_count: status.currently_due_count,
    },
    fetcher,
  });
  return result?.[0] === true || result === true ? status : null;
}

async function stripeRequest({
  config, url, method = "GET", params, idempotencyKey, fetcher,
  onMissingConnectedAccountPermission,
}) {
  const headers = { Authorization: `Bearer ${config.stripeSecret}` };
  const options = { method, headers, signal: AbortSignal.timeout(15_000) };
  if (params) {
    headers["Content-Type"] = "application/x-www-form-urlencoded";
    options.body = params.toString();
  }
  if (idempotencyKey) headers["Idempotency-Key"] = idempotencyKey;
  const path = new URL(url).pathname;
  const operation = path === stripeAccountsURL.replace("https://api.stripe.com", "")
    ? "account_create"
    : path === stripeAccountLinksURL.replace("https://api.stripe.com", "")
      ? "account_link"
      : path.startsWith("/v1/accounts/") && method === "POST"
        ? "account_update"
        : path.startsWith("/v1/accounts/") ? "account_retrieve" : "unknown";
  let response;
  try {
    response = await fetcher(url, options);
  } catch {
    // Network exceptions can include transport details. Log only the operation
    // category and allow the caller to return its normal retryable failure.
    console.error("Stripe Test Connect request failed", { operation, failure: "network" });
    return null;
  }
  const value = await response.json().catch(() => null);
  if (!response.ok) {
    const stripeError = value?.error && typeof value.error === "object" ? value.error : {};
    const safeToken = (candidate) => typeof candidate === "string"
      && /^[A-Za-z0-9_.:-]{1,80}$/.test(candidate) ? candidate : undefined;
    // Never log request bodies, account IDs, credentials, or Stripe's free-form
    // error message. The request ID and documented error fields are enough to
    // diagnose a missing restricted-key permission from the Staging logs.
    const errorCode = safeToken(stripeError.code);
    const requiredPermission = safeToken(stripeError.required_permission);
    console.error("Stripe Test Connect request failed", {
      operation,
      status: response.status,
      request_id: safeToken(response.headers.get("request-id")),
      error_type: safeToken(stripeError.type),
      error_code: errorCode,
      required_permission: requiredPermission,
    });
    if (operation === "account_create" && response.status === 403
        && errorCode === "more_permissions_required"
        && requiredPermission === "connected_account_write") {
      onMissingConnectedAccountPermission?.();
    }
    return null;
  }
  return value;
}

async function createAccount({ config, setup, userID, fetcher }) {
  const params = new URLSearchParams();
  // Creator accounts use Stripe Express. Stripe collects country during hosted
  // onboarding; defer capability request until that country is established.
  // The platform pays fees and bears payment losses under the approved model.
  params.set("controller[fees][payer]", "application");
  params.set("controller[losses][payments]", "application");
  params.set("controller[stripe_dashboard][type]", "express");
  params.set("metadata[cosign_environment]", "staging_test");
  let missingConnectedAccountPermission = false;
  const account = await stripeRequest({
    config,
    url: stripeAccountsURL,
    method: "POST",
    params,
    idempotencyKey: setup.idempotency_key,
    fetcher,
    onMissingConnectedAccountPermission: () => {
      missingConnectedAccountPermission = true;
    },
  });
  if (missingConnectedAccountPermission) {
    return { error: "payout_setup_permission_required" };
  }
  return account && account.object === "account" && accountIDPattern.test(account.id ?? "")
    ? { account } : null;
}

function base64URL(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function decodeBase64URL(value) {
  if (typeof value !== "string" || !base64URLPattern.test(value) || value.length > 2048) return null;
  try {
    const padded = value.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - value.length % 4) % 4);
    const binary = atob(padded);
    return Uint8Array.from(binary, (character) => character.charCodeAt(0));
  } catch {
    return null;
  }
}

async function hmacKey(secret) {
  return crypto.subtle.importKey(
    "raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"],
  );
}

async function createLinkToken(config, userID, purpose, now = Date.now(), handoffID = null) {
  const body = {
    sub: userID,
    purpose,
    exp: Math.floor(now / 1000) + tokenLifetimeSeconds,
    nonce: crypto.randomUUID(),
  };
  if (handoffID !== null) {
    if (typeof handoffID !== "string" || !uuidPattern.test(handoffID)) {
      throw new Error("invalid_handoff_id");
    }
    body.handoff_id = handoffID;
  }
  const payload = base64URL(new TextEncoder().encode(JSON.stringify(body)));
  const signature = new Uint8Array(await crypto.subtle.sign(
    "HMAC", await hmacKey(config.stateSecret), new TextEncoder().encode(payload),
  ));
  return `${payload}.${base64URL(signature)}`;
}

async function verifyLinkToken(config, token, purpose, now = Date.now()) {
  if (typeof token !== "string" || token.length > 4096) return null;
  const [payload, signature, extra] = token.split(".");
  if (!payload || !signature || extra !== undefined) return null;
  const signatureBytes = decodeBase64URL(signature);
  const payloadBytes = decodeBase64URL(payload);
  if (!signatureBytes || signatureBytes.length !== 32 || !payloadBytes) return null;
  const valid = await crypto.subtle.verify(
    "HMAC", await hmacKey(config.stateSecret), signatureBytes, new TextEncoder().encode(payload),
  );
  if (!valid) return null;
  let body;
  try { body = JSON.parse(new TextDecoder().decode(payloadBytes)); } catch { return null; }
  if (!uuidPattern.test(body?.sub ?? "") || body.purpose !== purpose
      || !Number.isSafeInteger(body.exp) || body.exp < Math.floor(now / 1000)
      || body.exp > Math.floor(now / 1000) + tokenLifetimeSeconds
      || !uuidPattern.test(body.nonce ?? "")) return null;
  const hasHandoffID = Object.prototype.hasOwnProperty.call(body, "handoff_id");
  if (hasHandoffID && (typeof body.handoff_id !== "string"
      || !uuidPattern.test(body.handoff_id))) return null;
  return { userID: body.sub, handoffID: hasHandoffID ? body.handoff_id : null };
}

async function accountMaterial({ config, userID, fetcher }) {
  const value = await callRPC({
    config,
    name: "get_creator_stripe_test_connect_material",
    body: { p_creator_user_id: userID },
    fetcher,
  });
  if (!Array.isArray(value) || value.length !== 1
      || !accountIDPattern.test(value[0]?.stripe_account_id ?? "")) return null;
  return value[0].stripe_account_id;
}

async function retrieveAccount({ config, accountID, fetcher }) {
  if (!accountIDPattern.test(accountID ?? "")) return null;
  const account = await stripeRequest({
    config,
    url: `${stripeAccountsURL}/${encodeURIComponent(accountID)}`,
    fetcher,
  });
  return account && account.object === "account" && account.id === accountID ? account : null;
}

async function requestTransfersCapability({ config, userID, account, fetcher }) {
  const country = account?.country;
  const transfers = account?.capabilities?.transfers;
  if (!account?.details_submitted || !/^[A-Z]{2}$/.test(country ?? "")
      || (transfers != null && transfers !== "unrequested")) return account;

  const params = new URLSearchParams();
  params.set("capabilities[transfers][requested]", "true");
  const updated = await stripeRequest({
    config,
    url: `${stripeAccountsURL}/${encodeURIComponent(account.id)}`,
    method: "POST",
    params,
    idempotencyKey: `cosign_test_transfers_${userID}`,
    fetcher,
  });
  return updated && updated.object === "account" && updated.id === account.id ? updated : null;
}

async function refreshAccountLink({ config, userID, accountID, handoffID = null, fetcher }) {
  const tokenTime = Date.now();
  const refreshToken = await createLinkToken(config, userID, "refresh", tokenTime, handoffID);
  const returnToken = await createLinkToken(config, userID, "return", tokenTime, handoffID);
  const params = new URLSearchParams();
  params.set("account", accountID);
  params.set("type", "account_onboarding");
  params.set("refresh_url", `${config.functionsURL}/refresh?token=${encodeURIComponent(refreshToken)}`);
  params.set("return_url", `${config.functionsURL}/return?token=${encodeURIComponent(returnToken)}`);
  params.set("collection_options[fields]", "eventually_due");
  const link = await stripeRequest({
    config,
    url: stripeAccountLinksURL,
    method: "POST",
    params,
    fetcher,
  });
  if (!link || link.object !== "account_link"
      || typeof link.url !== "string" || !Number.isSafeInteger(link.expires_at)
      || link.expires_at <= Math.floor(Date.now() / 1000)) return null;
  let parsedURL;
  try { parsedURL = new URL(link.url); } catch { return null; }
  if (parsedURL.protocol !== "https:" || parsedURL.hostname !== "connect.stripe.com"
      || parsedURL.username || parsedURL.password) return null;
  return { url: parsedURL.toString(), expires_at: new Date(link.expires_at * 1000).toISOString() };
}

async function beginSetup({ config, userID, fetcher }) {
  const value = await callRPC({
    config,
    name: "begin_creator_stripe_test_connect_setup",
    body: { p_creator_user_id: userID },
    fetcher,
  });
  if (!Array.isArray(value) || value.length !== 1 || !validSetup(value[0])) {
    const row = Array.isArray(value) && value.length === 1 ? value[0] : null;
    const reasons = !Array.isArray(value) ? ["not_array"]
      : value.length !== 1 ? ["unexpected_row_count"]
        : [
          row?.stripe_account_id === null
            || (typeof row?.stripe_account_id === "string" && accountIDPattern.test(row.stripe_account_id)),
          typeof row?.idempotency_key === "string" && accountCreateKeyPattern.test(row.idempotency_key),
          typeof row?.should_create === "boolean",
          typeof row?.creation_started_at === "string" && Number.isFinite(Date.parse(row.creation_started_at)),
        ].map((valid, index) => valid ? null : ["account_id_shape", "idempotency_key_shape", "create_flag_shape", "timestamp_shape"][index])
          .filter(Boolean);
    console.error("Stripe Test Connect setup reservation response invalid", { reasons });
    return null;
  }
  return value[0];
}

async function startSetup({ config, userID, fetcher }) {
  const setup = await beginSetup({ config, userID, fetcher });
  if (!setup) {
    console.error("Stripe Test Connect setup stopped", { stage: "reserve_setup" });
    return null;
  }
  let accountID = setup.stripe_account_id;
  if (setup.should_create) {
    const creation = await createAccount({ config, setup, userID, fetcher });
    if (creation?.error) return creation;
    if (!creation?.account) {
      console.error("Stripe Test Connect setup stopped", { stage: "create_account" });
      return null;
    }
    const account = creation.account;
    const bound = await callRPC({
      config,
      name: "bind_creator_stripe_test_connect_account",
      body: {
        p_creator_user_id: userID,
        p_stripe_account_id: account.id,
        p_idempotency_key: setup.idempotency_key,
      },
      fetcher,
    });
    if (!(bound?.[0] === true || bound === true)) {
      console.error("Stripe Test Connect setup stopped", { stage: "bind_account" });
      return null;
    }
    accountID = account.id;
  }
  let account = await retrieveAccount({ config, accountID, fetcher });
  if (!account) {
    console.error("Stripe Test Connect setup stopped", { stage: "retrieve_account" });
    return null;
  }
  account = await requestTransfersCapability({ config, userID, account, fetcher });
  if (!account) {
    console.error("Stripe Test Connect setup stopped", { stage: "request_transfers" });
    return null;
  }
  if (!await updateStatus({ config, userID, account, fetcher })) {
    console.error("Stripe Test Connect setup stopped", { stage: "save_status" });
    return null;
  }
  const handoffID = crypto.randomUUID();
  const link = await refreshAccountLink({ config, userID, accountID, handoffID, fetcher });
  if (!link) {
    console.error("Stripe Test Connect setup stopped", { stage: "create_account_link" });
    return null;
  }
  return link ? { ok: true, handoff_id: handoffID, ...link } : null;
}

async function statusForAuthenticatedUser({ config, userID, accessToken, fetcher }) {
  const accountID = await accountMaterial({ config, userID, fetcher });
  if (!accountID) {
    const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/get_my_creator_stripe_test_connect_status`, {
      method: "POST",
      headers: supabaseHeaders(config.publishableKey, accessToken),
      body: "{}",
      signal: AbortSignal.timeout(10_000),
    });
    const value = await response.json().catch(() => null);
    if (!response.ok || !value || typeof value !== "object" || Array.isArray(value)) return null;
    return value;
  }
  let account = await retrieveAccount({ config, accountID, fetcher });
  if (account) account = await requestTransfersCapability({ config, userID, account, fetcher });
  return account ? await updateStatus({ config, userID, account, fetcher }) : null;
}

async function handleReturn({ config, request, fetcher }) {
  const token = new URL(request.url).searchParams.get("token");
  const identity = await verifyLinkToken(config, token, "return");
  if (!identity) return htmlResponse(400, "Setup link expired", "Return to Cosign and continue payout setup again.");
  const { userID, handoffID } = identity;
  const accountID = await accountMaterial({ config, userID, fetcher });
  let account = accountID ? await retrieveAccount({ config, accountID, fetcher }) : null;
  if (account) account = await requestTransfersCapability({ config, userID, account, fetcher });
  if (!account || !await updateStatus({ config, userID, account, fetcher })) {
    return htmlResponse(503, "Status not refreshed", "Your information may still have been saved securely with Stripe.", handoffID);
  }
  return htmlResponse(200, "Payout status checked", "Open Wallet to see your current payout status.", handoffID);
}

async function handleRefresh({ config, request, fetcher }) {
  const token = new URL(request.url).searchParams.get("token");
  const identity = await verifyLinkToken(config, token, "refresh");
  if (!identity) return htmlResponse(400, "Setup link expired", "Return to Cosign and continue payout setup again.");
  const { userID, handoffID } = identity;
  const accountID = await accountMaterial({ config, userID, fetcher });
  const link = accountID
    ? await refreshAccountLink({ config, userID, accountID, handoffID, fetcher })
    : null;
  if (!link) return htmlResponse(503, "Setup link unavailable", "Return to Cosign and retry payout setup.");
  return new Response(null, {
    status: 303,
    headers: {
      Location: link.url,
      "Cache-Control": "no-store",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
    },
  });
}

export function createStripeTestConnectOnboardingHandler({ env, fetcher = fetch }) {
  return async function handleStripeTestConnectOnboarding(request) {
    const url = new URL(request.url);
    if (url.pathname.endsWith("/return") || url.pathname.endsWith("/refresh")) {
      const config = runtimeConfig(env);
      if (config.disabled) return htmlResponse(404, "Payout setup unavailable", "Return to Cosign for help.");
      if (config.configurationError) return htmlResponse(503, "Payout setup unavailable", "Return to Cosign for help.");
      if (request.method !== "GET") return htmlResponse(405, "Request unavailable", "Return to Cosign.");
      return url.pathname.endsWith("/return")
        ? await handleReturn({ config, request, fetcher })
        : await handleRefresh({ config, request, fetcher });
    }

    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    const config = runtimeConfig(env);
    if (config.disabled) return jsonResponse(404, { error: "payout_setup_unavailable" });
    if (config.configurationError) return jsonResponse(503, { error: "payout_setup_not_configured" });

    const accessToken = bearerToken(request);
    if (!accessToken) return jsonResponse(401, { error: "auth_required" });
    const userID = await verifiedUser({ config, accessToken, fetcher });
    if (!userID) return jsonResponse(401, { error: "auth_required" });

    const body = await readRequestBody(request);
    if (!body) return jsonResponse(400, { error: "invalid_request" });
    if (body.action === "status") {
      const status = await statusForAuthenticatedUser({ config, userID, accessToken, fetcher });
      return status ? jsonResponse(200, { ok: true, status })
        : jsonResponse(503, { error: "payout_status_unavailable" });
    }

    const link = await startSetup({ config, userID, fetcher });
    if (link?.error === "payout_setup_permission_required") {
      return jsonResponse(409, { error: "payout_setup_permission_required" });
    }
    return link ? jsonResponse(200, link)
      : jsonResponse(502, { error: "payout_setup_failed" });
  };
}

export const stripeTestConnectInternals = {
  accountStatus,
  accountIDPattern,
  createLinkToken,
  decodeBase64URL,
  runtimeConfig,
  verifyLinkToken,
};
