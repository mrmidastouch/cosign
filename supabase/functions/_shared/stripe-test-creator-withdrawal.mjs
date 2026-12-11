const stagingSupabaseHost = "uezrfdruqotvwzlzglqi.supabase.co";
const stripeTransfersURL = "https://api.stripe.com/v1/transfers";
const stripeBalanceURL = "https://api.stripe.com/v1/balance";
const stripeBalanceSettingsURL = "https://api.stripe.com/v1/balance_settings";
const stripePayoutsURL = "https://api.stripe.com/v1/payouts";
const maxBodyBytes = 4 * 1024;
const uuidPattern = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const accountPattern = /^acct_[A-Za-z0-9]+$/;
const transferPattern = /^tr_[A-Za-z0-9]+$/;
const payoutPattern = /^po_[A-Za-z0-9]+$/;

function envValue(env, key) {
  const value = env?.[key];
  return typeof value === "string" ? value.trim() : "";
}

function keyFromEnvironment(env, collectionName, legacyName) {
  const value = envValue(env, collectionName);
  if (value) {
    try {
      const parsed = JSON.parse(value);
      if (typeof parsed?.default === "string" && parsed.default.trim()) return parsed.default.trim();
    } catch {
      if (/^sb_(?:secret|publishable)_/.test(value)) return value;
    }
  }
  return envValue(env, legacyName);
}

export function stripeTestWithdrawalTargetAllowed({ enabled, mode, backendEnvironment, supabaseURL }) {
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
  if (!stripeTestWithdrawalTargetAllowed({
    enabled: envValue(env, "COSIGN_STRIPE_TEST_WITHDRAWAL_ENABLED"),
    mode: envValue(env, "COSIGN_STRIPE_WITHDRAWAL_MODE"),
    backendEnvironment: envValue(env, "COSIGN_BACKEND_ENV"),
    supabaseURL,
  })) return { disabled: true };

  const publishableKey = keyFromEnvironment(env, "SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
  const serviceKey = keyFromEnvironment(env, "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
  const stripeWithdrawalSecret = envValue(env, "STRIPE_TEST_WITHDRAWAL_SECRET_KEY");
  if (!publishableKey || !serviceKey
      || !/^rk_test_[A-Za-z0-9_]{16,}$/.test(stripeWithdrawalSecret)) {
    return { configurationError: true };
  }
  return {
    supabaseURL: new URL(supabaseURL).origin,
    publishableKey,
    serviceKey,
    stripeWithdrawalSecret,
  };
}

function bearerToken(request) {
  const header = request.headers.get("authorization") ?? "";
  if (header.length > 8192) return null;
  return /^Bearer\s+([^\s]+)$/i.exec(header)?.[1] ?? null;
}

async function readBody(request) {
  const length = request.headers.get("content-length");
  if (length !== null && Number.isFinite(Number(length)) && Number(length) > maxBodyBytes) return null;
  let raw;
  try { raw = await request.text(); } catch { return null; }
  if (new TextEncoder().encode(raw).byteLength > maxBodyBytes) return null;
  try {
    const body = JSON.parse(raw);
    if (!body || typeof body !== "object" || Array.isArray(body)
        || !uuidPattern.test(body.request_id ?? "")
        || Object.keys(body).some((key) => !["request_id", "retry_failed"].includes(key))
        || (Object.hasOwn(body, "retry_failed") && typeof body.retry_failed !== "boolean")) return null;
    return { requestID: body.request_id, retryFailed: body.retry_failed === true };
  } catch {
    return null;
  }
}

async function verifiedUser({ config, token, fetcher }) {
  const response = await fetcher(`${config.supabaseURL}/auth/v1/user`, {
    method: "GET",
    headers: { apikey: config.publishableKey, Authorization: `Bearer ${token}` },
    signal: AbortSignal.timeout(10_000),
  });
  const user = await response.json().catch(() => null);
  return response.ok && uuidPattern.test(user?.id ?? "") ? user.id : null;
}

async function callRPC({ config, name, body, fetcher }) {
  const key = config.serviceKey;
  const bearer = key.startsWith("sb_secret_") ? null : key;
  const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: supabaseHeaders(key, bearer),
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(12_000),
  });
  const value = await response.json().catch(() => null);
  return response.ok ? value : null;
}

function validClaim(value, expectedOwnerID, expectedRequestID) {
  return value && value.owner_user_id === expectedOwnerID
    && value.request_id === expectedRequestID
    && uuidPattern.test(value.withdrawal_id ?? "")
    && accountPattern.test(value.stripe_account_id ?? "")
    && ["requested"].includes(value.status)
    && ["processing", "pending", "failed"].includes(value.payout_state)
    && Number.isInteger(value.payout_attempt) && value.payout_attempt >= 1 && value.payout_attempt <= 100
    && Number.isSafeInteger(value.amount_minor) && value.amount_minor > 0
    && Number.isSafeInteger(value.payout_amount_minor) && value.payout_amount_minor > 0
    && value.payout_amount_minor <= value.amount_minor
    && typeof value.currency_code === "string" && /^[A-Z]{3}$/.test(value.currency_code)
    && (value.stripe_transfer_id === null || transferPattern.test(value.stripe_transfer_id))
    && (value.stripe_payout_id === null || payoutPattern.test(value.stripe_payout_id));
}

function stripeHeaders(config, idempotencyKey, connectedAccountID) {
  const headers = {
    Authorization: `Bearer ${config.stripeWithdrawalSecret}`,
    "Content-Type": "application/x-www-form-urlencoded",
  };
  if (idempotencyKey) headers["Idempotency-Key"] = idempotencyKey;
  if (connectedAccountID) headers["Stripe-Account"] = connectedAccountID;
  return headers;
}

async function stripeJSON(fetcher, url, options) {
  let response;
  try {
    response = await fetcher(url, { ...options, signal: AbortSignal.timeout(15_000) });
  } catch {
    return { transient: true, value: null, status: 0 };
  }
  const value = await response.json().catch(() => null);
  return { transient: response.status === 429 || response.status >= 500,
    value, status: response.status };
}

function transferParameters(claim) {
  const params = new URLSearchParams();
  params.set("amount", String(claim.payout_amount_minor));
  params.set("currency", claim.currency_code.toLowerCase());
  params.set("destination", claim.stripe_account_id);
  params.set("metadata[cosign_withdrawal_id]", claim.withdrawal_id);
  params.set("metadata[cosign_payout_attempt]", String(claim.payout_attempt));
  return params;
}

function validTransfer(value, claim) {
  const destination = typeof value?.destination === "string" ? value.destination : value?.destination?.id;
  return value?.object === "transfer" && transferPattern.test(value.id ?? "")
    && value.livemode === false && value.amount === claim.payout_amount_minor
    && value.currency === claim.currency_code.toLowerCase()
    && destination === claim.stripe_account_id
    && value.metadata?.cosign_withdrawal_id === claim.withdrawal_id
    && value.metadata?.cosign_payout_attempt === String(claim.payout_attempt);
}

function validBalance(value, claim) {
  if (value?.object !== "balance" || value.livemode !== false || !Array.isArray(value.available)) return null;
  const available = value.available
    .filter((entry) => entry?.currency === claim.currency_code.toLowerCase()
      && Number.isSafeInteger(entry.amount) && entry.amount >= 0)
    .reduce((sum, entry) => sum + entry.amount, 0);
  return Number.isSafeInteger(available) ? available : null;
}

function payoutParameters(claim) {
  const params = new URLSearchParams();
  params.set("amount", String(claim.payout_amount_minor));
  params.set("currency", claim.currency_code.toLowerCase());
  params.set("method", "standard");
  params.set("description", "Cosign creator withdrawal");
  params.set("metadata[cosign_withdrawal_id]", claim.withdrawal_id);
  params.set("metadata[cosign_payout_attempt]", String(claim.payout_attempt));
  return params;
}

function manualPayoutScheduleParameters() {
  const params = new URLSearchParams();
  params.set("payments[payouts][schedule][interval]", "manual");
  return params;
}

function validManualPayoutSchedule(value) {
  return value?.object === "balance_settings"
    && value.payments?.payouts?.schedule?.interval === "manual"
    && value.payments?.payouts?.status === "enabled";
}

function validPayout(value, claim) {
  return value?.object === "payout" && payoutPattern.test(value.id ?? "")
    && value.livemode === false && value.amount === claim.payout_amount_minor
    && value.currency === claim.currency_code.toLowerCase()
    && value.status === "pending"
    && value.metadata?.cosign_withdrawal_id === claim.withdrawal_id
    && value.metadata?.cosign_payout_attempt === String(claim.payout_attempt);
}

function publicResult(status, payoutState, claim) {
  return {
    ok: true,
    request_id: claim.request_id,
    status,
    payout_state: payoutState,
    amount_minor: claim.amount_minor,
    payout_amount_minor: claim.payout_amount_minor,
    currency_code: claim.currency_code,
  };
}

function normalizedFailureCode(value, phase) {
  const code = value?.error?.code ?? "";
  if (phase === "payout" && ["account_invalid", "account_country_invalid_address", "external_account_disabled"].includes(code)) {
    return "payout_destination_needs_update";
  }
  return "provider_rejected";
}

export function createStripeTestCreatorWithdrawalHandler({ env = {}, fetcher = fetch } = {}) {
  return async function handle(request) {
    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    const config = runtimeConfig(env);
    if (config.disabled) return jsonResponse(404, { error: "not_found" });
    if (config.configurationError) return jsonResponse(503, { error: "payout_configuration_unavailable" });
    const body = await readBody(request);
    if (!body) return jsonResponse(400, { error: "invalid_request" });
    const token = bearerToken(request);
    if (!token) return jsonResponse(401, { error: "auth_required" });
    const ownerID = await verifiedUser({ config, token, fetcher });
    if (!ownerID) return jsonResponse(401, { error: "auth_required" });

    let claim;
    try {
      claim = await callRPC({
        config,
        name: "begin_creator_wallet_withdrawal_payout",
        body: { p_owner_user_id: ownerID, p_request_id: body.requestID,
          p_retry_failed: body.retryFailed },
        fetcher,
      });
    } catch {
      return jsonResponse(503, { error: "payout_status_unavailable" });
    }
    if (!claim || claim.request_id !== body.requestID || claim.status === "cancelled") {
      return jsonResponse(409, { error: "withdrawal_request_unavailable" });
    }
    if (claim.status === "paid" || claim.payout_state === "pending") {
      return jsonResponse(200, publicResult(claim.status, claim.payout_state, claim));
    }
    if (!validClaim(claim, ownerID, body.requestID)) {
      return jsonResponse(503, { error: "payout_status_unavailable" });
    }
    if (claim.payout_state === "failed" && !body.retryFailed) {
      return jsonResponse(200, publicResult(claim.status, claim.payout_state, claim));
    }

    // Stripe otherwise defaults connected accounts to automatic payouts. Set
    // manual on the exact Express account before transferring funds so a
    // scheduled payout cannot race Cosign's Creator withdrawal request.
    const payoutSettings = await stripeJSON(fetcher, stripeBalanceSettingsURL, {
      method: "POST",
      headers: stripeHeaders(config, null, claim.stripe_account_id),
      body: manualPayoutScheduleParameters().toString(),
    });
    if (payoutSettings.transient) return jsonResponse(503, { error: "payout_processing" });
    if (payoutSettings.status < 200 || payoutSettings.status >= 300
        || !validManualPayoutSchedule(payoutSettings.value)) {
      await callRPC({ config, name: "record_creator_wallet_withdrawal_payout_failure",
        body: { p_owner_user_id: ownerID, p_request_id: claim.request_id,
          p_attempt_number: claim.payout_attempt, p_error_code: "provider_rejected" }, fetcher });
      return jsonResponse(409, { error: "payout_needs_attention", payout_state: "failed" });
    }

    let transferID = claim.stripe_transfer_id;
    if (!transferID) {
      const transferKey = `cosign_creator_withdrawal_transfer_${claim.request_id}_${claim.payout_attempt}`;
      const result = await stripeJSON(fetcher, stripeTransfersURL, {
        method: "POST",
        headers: stripeHeaders(config, transferKey),
        body: transferParameters(claim).toString(),
      });
      if (result.transient) return jsonResponse(503, { error: "payout_processing" });
      if (result.status < 200 || result.status >= 300) {
        const errorCode = normalizedFailureCode(result.value, "transfer");
        await callRPC({ config, name: "record_creator_wallet_withdrawal_payout_failure",
          body: { p_owner_user_id: ownerID, p_request_id: claim.request_id,
            p_attempt_number: claim.payout_attempt, p_error_code: errorCode }, fetcher });
        return jsonResponse(409, { error: "payout_needs_attention", payout_state: "failed" });
      }
      if (!validTransfer(result.value, claim)) {
        return jsonResponse(503, { error: "payout_status_unavailable" });
      }
      transferID = result.value.id;
      const saved = await callRPC({ config, name: "record_creator_wallet_withdrawal_transfer",
        body: { p_owner_user_id: ownerID, p_request_id: claim.request_id,
          p_connected_account_id: claim.stripe_account_id, p_transfer_id: transferID }, fetcher });
      if (saved !== true) return jsonResponse(503, { error: "payout_processing" });
    }

    const balance = await stripeJSON(fetcher, stripeBalanceURL, {
      method: "GET", headers: stripeHeaders(config, null, claim.stripe_account_id),
    });
    const availableMinor = balance.status >= 200 && balance.status < 300
      ? validBalance(balance.value, claim) : null;
    if (balance.transient || availableMinor === null) {
      return jsonResponse(503, { error: "payout_processing" });
    }
    if (availableMinor < claim.payout_amount_minor) {
      return jsonResponse(202, publicResult("requested", "processing", claim));
    }

    const payoutKey = `cosign_creator_withdrawal_payout_${claim.request_id}_${claim.payout_attempt}`;
    const payoutResult = await stripeJSON(fetcher, stripePayoutsURL, {
      method: "POST",
      headers: stripeHeaders(config, payoutKey, claim.stripe_account_id),
      body: payoutParameters(claim).toString(),
    });
    if (payoutResult.transient) return jsonResponse(503, { error: "payout_processing" });
    if (payoutResult.status < 200 || payoutResult.status >= 300) {
      // The connected balance may change between the balance read and payout
      // creation. Keep the reservation processing so balance.available can
      // safely resume the same idempotent payout attempt.
      if (payoutResult.value?.error?.code === "balance_insufficient") {
        return jsonResponse(202, publicResult("requested", "processing", claim));
      }
      const errorCode = normalizedFailureCode(payoutResult.value, "payout");
      await callRPC({ config, name: "record_creator_wallet_withdrawal_payout_failure",
        body: { p_owner_user_id: ownerID, p_request_id: claim.request_id,
          p_attempt_number: claim.payout_attempt, p_error_code: errorCode }, fetcher });
      return jsonResponse(409, { error: "payout_needs_attention", payout_state: "failed" });
    }
    if (!validPayout(payoutResult.value, claim)) {
      return jsonResponse(503, { error: "payout_status_unavailable" });
    }
    const savedPayout = await callRPC({ config,
      name: "record_creator_wallet_withdrawal_payout_created",
      body: {
        p_owner_user_id: ownerID,
        p_request_id: claim.request_id,
        p_connected_account_id: claim.stripe_account_id,
        p_attempt_number: claim.payout_attempt,
        p_payout_id: payoutResult.value.id,
        p_amount_minor: claim.payout_amount_minor,
        p_currency_code: claim.currency_code,
      }, fetcher,
    });
    if (!savedPayout || savedPayout.payout_state !== "pending") {
      return jsonResponse(503, { error: "payout_status_unavailable" });
    }
    return jsonResponse(200, publicResult("requested", "pending", claim));
  };
}
