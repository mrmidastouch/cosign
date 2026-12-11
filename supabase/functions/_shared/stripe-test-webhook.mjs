import {
  configuredServiceKey, envValue, isWebhookSecret, jsonResponse, maximumBodyBytes,
  readBoundedPayload, serviceHeaders, sha256Hex, verifyStripeSignature,
} from "./stripe-webhook-transport.mjs";

export { sha256Hex, verifyStripeSignature as verifyStripeTestSignature };

const stagingSupabaseHost = "uezrfdruqotvwzlzglqi.supabase.co";
const obligationIDPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const paymentQuoteIDPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const eventIDPattern = /^evt_[A-Za-z0-9]+$/;
const paymentIntentIDPattern = /^pi_[A-Za-z0-9]+$/;
const refundIDPattern = /^re_[A-Za-z0-9]+$/;
const disputeIDPattern = /^dp_[A-Za-z0-9]+$/;
const connectedAccountIDPattern = /^acct_[A-Za-z0-9]+$/;
const payoutIDPattern = /^po_[A-Za-z0-9]+$/;
const stripeBalanceURL = "https://api.stripe.com/v1/balance";
const stripePayoutsURL = "https://api.stripe.com/v1/payouts";

export function stripeTestWebhookTargetAllowed({ enabled, mode, backendEnvironment, supabaseURL }) {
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

/** Map captured PaymentIntents and settled Test adjustments for the
 * Staging-only Test Wallet and its connected payout account.
 */
export function mapStripeTestEvent(event) {
  if (!event || typeof event !== "object" || Array.isArray(event)
      || event.object !== "event" || event.livemode !== false
      || typeof event.id !== "string" || !eventIDPattern.test(event.id)
      || !Number.isSafeInteger(event.created) || event.created <= 0) return null;
  if (event.account !== undefined && event.account !== null) {
    if (typeof event.account !== "string" || !connectedAccountIDPattern.test(event.account)) return null;
    if (event.type === "balance.available") {
      const balance = event.data?.object;
      if (!balance || typeof balance !== "object" || Array.isArray(balance)
          || balance.object !== "balance") return null;
      return { ignored: false, eventType: "creator_wallet_balance_available", connectedAccountID: event.account };
    }
    if (!(["payout.paid", "payout.failed"].includes(event.type))) return { ignored: true };
    const payout = event.data?.object;
    const metadata = payout?.metadata;
    const withdrawalID = metadata?.cosign_withdrawal_id;
    const attemptNumber = metadata?.cosign_payout_attempt;
    const eventStatus = event.type === "payout.paid" ? "paid" : "failed";
    if (!payout || typeof payout !== "object" || Array.isArray(payout)
        || payout.object !== "payout" || payout.livemode !== false
        || payout.status !== eventStatus
        || typeof payout.id !== "string" || !payoutIDPattern.test(payout.id)
        || typeof withdrawalID !== "string" || !obligationIDPattern.test(withdrawalID)
        || typeof attemptNumber !== "string" || !/^[1-9][0-9]{0,2}$/.test(attemptNumber)
        || Number(attemptNumber) > 100
        || !Number.isSafeInteger(payout.amount) || payout.amount <= 0
        || payout.amount > Number.MAX_SAFE_INTEGER
        || typeof payout.currency !== "string" || !/^[a-z]{3}$/.test(payout.currency)) return null;
    return {
      ignored: false,
      eventType: "creator_wallet_payout",
      providerEventID: event.id,
      connectedAccountID: event.account,
      withdrawalID,
      attemptNumber: Number(attemptNumber),
      payoutID: payout.id,
      eventStatus,
      amountMinor: payout.amount,
      currencyCode: payout.currency.toUpperCase(),
      occurredAt: new Date(event.created * 1000).toISOString(),
    };
  }
  if (event.type === "payout.paid" || event.type === "payout.failed") return null;
  const isRefund = event.type === "refund.created" || event.type === "refund.updated";
  if (isRefund || event.type === "charge.dispute.closed") {
    const adjustment = event.data?.object;
    const objectType = isRefund ? "refund" : "dispute";
    const idPattern = isRefund ? refundIDPattern : disputeIDPattern;
    if (!adjustment || typeof adjustment !== "object" || Array.isArray(adjustment)
        || adjustment.object !== objectType || adjustment.livemode !== false
        || typeof adjustment.id !== "string" || !idPattern.test(adjustment.id)) return null;
    if (adjustment.status !== (isRefund ? "succeeded" : "lost")) return { ignored: true };
    const paymentIntentID = typeof adjustment.payment_intent === "string"
      ? adjustment.payment_intent : adjustment.payment_intent?.id;
    if (typeof paymentIntentID !== "string" || !paymentIntentIDPattern.test(paymentIntentID)
        || !Number.isSafeInteger(adjustment.amount) || adjustment.amount <= 0
        || adjustment.amount > 99_999_999
        || typeof adjustment.currency !== "string" || !/^[a-z]{3}$/.test(adjustment.currency)) return null;
    return {
      ignored: false,
      eventType: isRefund ? "refund" : "chargeback",
      providerEventID: event.id,
      providerObjectID: paymentIntentID,
      providerAdjustmentID: adjustment.id,
      occurredAt: new Date(event.created * 1000).toISOString(),
      amountMinor: adjustment.amount,
      currencyCode: adjustment.currency.toUpperCase(),
    };
  }
  if (event.type !== "payment_intent.succeeded") return { ignored: true };

  const paymentIntent = event.data?.object;
  const metadata = paymentIntent?.metadata;
  const paymentIntentID = paymentIntent?.id;
  const amountMinor = paymentIntent?.amount_received;
  const currency = paymentIntent?.currency;
  const obligationID = metadata?.cosign_obligation_id;
  const quoteID = metadata?.cosign_payment_quote_id;
  if (!paymentIntent || typeof paymentIntent !== "object" || Array.isArray(paymentIntent)
      || paymentIntent.object !== "payment_intent" || paymentIntent.status !== "succeeded"
      || typeof paymentIntentID !== "string" || !paymentIntentIDPattern.test(paymentIntentID)
      || paymentIntent.livemode !== false
      || !Number.isSafeInteger(amountMinor) || amountMinor <= 0
      || amountMinor > Number.MAX_SAFE_INTEGER
      || typeof currency !== "string" || !/^[a-z]{3}$/.test(currency)) {
    return null;
  }
  if (obligationID === undefined || obligationID === null || obligationID === "") {
    return { ignored: true };
  }
  if (typeof obligationID !== "string" || !obligationIDPattern.test(obligationID)) return null;
  // Earlier Staging PaymentIntents predate fee quotes. A valid Test-mode
  // success for one of those objects is unsupported, so acknowledge it without
  // changing the obligation or retrying it as a malformed webhook forever.
  if (typeof quoteID !== "string" || !paymentQuoteIDPattern.test(quoteID)) {
    return { ignored: true };
  }
  return {
    ignored: false,
    obligationID,
    quoteID,
    providerEventID: event.id,
    providerObjectID: paymentIntentID,
    eventType: "funds_received",
    occurredAt: new Date(event.created * 1000).toISOString(),
    amountMinor,
    currencyCode: currency.toUpperCase(),
  };
}

function configuration(env) {
  const supabaseURL = envValue(env, "SUPABASE_URL");
  const serviceKey = configuredServiceKey(env);
  const accountWebhookSecret = envValue(env, "STRIPE_TEST_WEBHOOK_SECRET");
  const connectWebhookSecret = envValue(env, "STRIPE_TEST_CONNECT_WEBHOOK_SECRET");
  const allowed = stripeTestWebhookTargetAllowed({
    enabled: envValue(env, "COSIGN_STRIPE_TEST_WEBHOOK_ENABLED"),
    mode: envValue(env, "COSIGN_STRIPE_WEBHOOK_MODE"),
    backendEnvironment: envValue(env, "COSIGN_BACKEND_ENV"),
    supabaseURL,
  });
  if (!allowed || !serviceKey || !isWebhookSecret(accountWebhookSecret)
      || (connectWebhookSecret && !isWebhookSecret(connectWebhookSecret))) return null;
  return {
    supabaseURL: new URL(supabaseURL).origin,
    serviceKey,
    webhookSecrets: [accountWebhookSecret, connectWebhookSecret].filter(Boolean),
    stripeWithdrawalSecret: envValue(env, "STRIPE_TEST_WITHDRAWAL_SECRET_KEY"),
    withdrawalEnabled: envValue(env, "COSIGN_STRIPE_TEST_WITHDRAWAL_ENABLED") === "true"
      && envValue(env, "COSIGN_STRIPE_WITHDRAWAL_MODE") === "test",
  };
}

async function callServiceRPC({ config, name, body, fetcher }) {
  const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: serviceHeaders(config),
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(10_000),
  });
  const result = await response.json().catch(() => null);
  if (!response.ok) throw new Error("payout_worker_rpc_unavailable");
  return result;
}

function connectedStripeHeaders(config, accountID, idempotencyKey = null) {
  const headers = {
    Authorization: `Bearer ${config.stripeWithdrawalSecret}`,
    "Content-Type": "application/x-www-form-urlencoded",
    "Stripe-Account": accountID,
  };
  if (idempotencyKey) headers["Idempotency-Key"] = idempotencyKey;
  return headers;
}

async function stripeRequest({ fetcher, url, method = "GET", headers, body }) {
  const response = await fetcher(url, {
    method,
    headers,
    ...(body === undefined ? {} : { body }),
    signal: AbortSignal.timeout(15_000),
  });
  const value = await response.json().catch(() => null);
  return { status: response.status, value };
}

function validAvailableBalance(value, currencyCode) {
  if (value?.object !== "balance" || value.livemode !== false || !Array.isArray(value.available)) return null;
  const amount = value.available.filter((entry) => entry?.currency === currencyCode.toLowerCase()
    && Number.isSafeInteger(entry.amount) && entry.amount >= 0)
    .reduce((sum, entry) => sum + entry.amount, 0);
  return Number.isSafeInteger(amount) ? amount : null;
}

function validWithdrawalCandidate(value, accountID) {
  return value && obligationIDPattern.test(value.owner_user_id ?? "")
    && obligationIDPattern.test(value.request_id ?? "")
    && obligationIDPattern.test(value.withdrawal_id ?? "")
    && value.stripe_account_id === accountID
    && Number.isSafeInteger(value.payout_attempt) && value.payout_attempt >= 1 && value.payout_attempt <= 100
    && Number.isSafeInteger(value.amount_minor) && value.amount_minor > 0
    && Number.isSafeInteger(value.payout_amount_minor) && value.payout_amount_minor > 0
    && value.payout_amount_minor <= value.amount_minor
    && typeof value.currency_code === "string" && /^[A-Z]{3}$/.test(value.currency_code);
}

function validConnectedPayout(value, claim) {
  return value?.object === "payout" && payoutIDPattern.test(value.id ?? "")
    && value.livemode === false && value.status === "pending"
    && value.amount === claim.payout_amount_minor
    && value.currency === claim.currency_code.toLowerCase()
    && value.metadata?.cosign_withdrawal_id === claim.withdrawal_id
    && value.metadata?.cosign_payout_attempt === String(claim.payout_attempt);
}

async function startAvailableCreatorPayouts({ config, accountID, fetcher }) {
  const candidates = await callServiceRPC({
    config,
    name: "list_creator_wallet_processing_payouts",
    body: { p_connected_account_id: accountID },
    fetcher,
  });
  if (!Array.isArray(candidates) || candidates.length > 20
      || !candidates.every((candidate) => validWithdrawalCandidate(candidate, accountID))) {
    throw new Error("payout_worker_queue_invalid");
  }
  if (candidates.length === 0) return 0;
  if (!/^rk_test_[A-Za-z0-9_]{16,}$/.test(config.stripeWithdrawalSecret)) {
    throw new Error("payout_worker_not_configured");
  }

  const balance = await stripeRequest({ fetcher, url: stripeBalanceURL,
    headers: connectedStripeHeaders(config, accountID) });
  if (balance.status < 200 || balance.status >= 300) throw new Error("connected_balance_unavailable");
  const availableByCurrency = new Map();
  for (const currencyCode of new Set(candidates.map((claim) => claim.currency_code))) {
    const availableMinor = validAvailableBalance(balance.value, currencyCode);
    if (availableMinor !== null) availableByCurrency.set(currencyCode, availableMinor);
  }

  let started = 0;
  for (const claim of candidates) {
    const availableMinor = availableByCurrency.get(claim.currency_code);
    if (!Number.isSafeInteger(availableMinor)) continue;
    if (claim.payout_amount_minor > availableMinor) continue;
    const params = new URLSearchParams();
    params.set("amount", String(claim.payout_amount_minor));
    params.set("currency", claim.currency_code.toLowerCase());
    params.set("method", "standard");
    params.set("description", "Cosign creator withdrawal");
    params.set("metadata[cosign_withdrawal_id]", claim.withdrawal_id);
    params.set("metadata[cosign_payout_attempt]", String(claim.payout_attempt));
    const payout = await stripeRequest({
      fetcher,
      url: stripePayoutsURL,
      method: "POST",
      headers: connectedStripeHeaders(
        config, accountID,
        `cosign_creator_withdrawal_payout_${claim.request_id}_${claim.payout_attempt}`,
      ),
      body: params.toString(),
    });
    if (payout.status === 429 || payout.status >= 500) throw new Error("connected_payout_provider_unavailable");
    if (payout.status < 200 || payout.status >= 300) {
      if (payout.value?.error?.code === "balance_insufficient") continue;
      const destinationError = ["account_invalid", "account_country_invalid_address", "external_account_disabled"]
        .includes(payout.value?.error?.code);
      await callServiceRPC({
        config,
        name: "record_creator_wallet_withdrawal_payout_failure",
        body: {
          p_owner_user_id: claim.owner_user_id,
          p_request_id: claim.request_id,
          p_attempt_number: claim.payout_attempt,
          p_error_code: destinationError ? "payout_destination_needs_update" : "provider_rejected",
        },
        fetcher,
      });
      continue;
    }
    if (!validConnectedPayout(payout.value, claim)) throw new Error("connected_payout_response_invalid");
    const recorded = await callServiceRPC({
      config,
      name: "record_creator_wallet_withdrawal_payout_created",
      body: {
        p_owner_user_id: claim.owner_user_id,
        p_request_id: claim.request_id,
        p_connected_account_id: accountID,
        p_attempt_number: claim.payout_attempt,
        p_payout_id: payout.value.id,
        p_amount_minor: claim.payout_amount_minor,
        p_currency_code: claim.currency_code,
      },
      fetcher,
    });
    if (!recorded || recorded.payout_state !== "pending") throw new Error("connected_payout_record_failed");
    availableByCurrency.set(claim.currency_code, availableMinor - claim.payout_amount_minor);
    started += 1;
  }
  return started;
}

async function callPaymentReducer({ config, facts, payloadHash, fetcher }) {
  const headers = {
    apikey: config.serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (!config.serviceKey.startsWith("sb_secret_")) {
    headers.Authorization = `Bearer ${config.serviceKey}`;
  }
  const response = await fetcher(
    `${config.supabaseURL}/rest/v1/rpc/apply_verified_stripe_test_payment_succeeded_event`,
    {
      method: "POST",
      headers,
      body: JSON.stringify({
        p_obligation_id: facts.obligationID,
        p_provider_event_id: facts.providerEventID,
        p_occurred_at: facts.occurredAt,
        p_amount_minor: facts.amountMinor,
        p_currency_code: facts.currencyCode,
        p_payload_sha256: payloadHash,
        p_provider_object_id: facts.providerObjectID,
        p_quote_id: facts.quoteID,
      }),
      signal: AbortSignal.timeout(10_000),
    },
  );
  const result = await response.json().catch(() => null);
  if (!response.ok || !Array.isArray(result) || result.length !== 1
      || typeof result[0]?.duplicate !== "boolean") {
    throw new Error("payment_reducer_unavailable");
  }
  return result[0];
}

async function callPaymentAdjustmentReducer({ config, facts, payloadHash, fetcher }) {
  const headers = {
    apikey: config.serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (!config.serviceKey.startsWith("sb_secret_")) {
    headers.Authorization = `Bearer ${config.serviceKey}`;
  }
  const response = await fetcher(
    `${config.supabaseURL}/rest/v1/rpc/apply_verified_stripe_test_payment_adjustment_provider_event`,
    {
      method: "POST",
      headers,
      body: JSON.stringify({
        p_provider_event_id: facts.providerEventID,
        p_event_type: facts.eventType,
        p_occurred_at: facts.occurredAt,
        p_amount_minor: facts.amountMinor,
        p_currency_code: facts.currencyCode,
        p_payload_sha256: payloadHash,
        p_provider_object_id: facts.providerObjectID,
        p_provider_adjustment_id: facts.providerAdjustmentID,
      }),
      signal: AbortSignal.timeout(10_000),
    },
  );
  const result = await response.json().catch(() => null);
  if (!response.ok || !Array.isArray(result) || result.length > 1
      || (result.length === 1 && typeof result[0]?.duplicate !== "boolean")) {
    throw new Error("payment_adjustment_reducer_unavailable");
  }
  return result[0] ?? { ignored: true };
}

async function callCreatorWalletPayoutReducer({ config, facts, payloadHash, fetcher }) {
  const headers = {
    apikey: config.serviceKey,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
  if (!config.serviceKey.startsWith("sb_secret_")) {
    headers.Authorization = `Bearer ${config.serviceKey}`;
  }
  const response = await fetcher(
    `${config.supabaseURL}/rest/v1/rpc/apply_creator_wallet_withdrawal_payout_event`,
    {
      method: "POST",
      headers,
      body: JSON.stringify({
        p_provider_event_id: facts.providerEventID,
        p_payload_sha256: payloadHash,
        p_withdrawal_id: facts.withdrawalID,
        p_connected_account_id: facts.connectedAccountID,
        p_attempt_number: facts.attemptNumber,
        p_payout_id: facts.payoutID,
        p_event_status: facts.eventStatus,
        p_amount_minor: facts.amountMinor,
        p_currency_code: facts.currencyCode,
        p_created_at: facts.occurredAt,
      }),
      signal: AbortSignal.timeout(10_000),
    },
  );
  const result = await response.json().catch(() => null);
  if (!response.ok || !result || typeof result.accepted !== "boolean"
      || (result.duplicate !== undefined && typeof result.duplicate !== "boolean")) {
    throw new Error("creator_wallet_payout_reducer_unavailable");
  }
  return result;
}

export function createStripeTestWebhookHandler({ env, fetcher = fetch, now = () => Date.now() }) {
  return async function handleStripeTestWebhook(request) {
    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    if (request.headers.has("origin")) return jsonResponse(403, { error: "forbidden" });
    const config = configuration(env);
    if (!config) return jsonResponse(404, { error: "not_found" });
    const contentLengthHeader = request.headers.get("content-length");
    const contentLength = contentLengthHeader === null ? null : Number(contentLengthHeader);
    if (contentLength !== null && Number.isFinite(contentLength) && contentLength > maximumBodyBytes) {
      return jsonResponse(413, { error: "payload_too_large" });
    }
    const body = await readBoundedPayload(request);
    if (body.tooLarge) return jsonResponse(413, { error: "payload_too_large" });
    if (body.invalid || typeof body.payload !== "string") {
      return jsonResponse(400, { error: "invalid_payload" });
    }
    const payload = body.payload;
    const signature = request.headers.get("stripe-signature");
    let signatureVerified = false;
    for (const webhookSecret of config.webhookSecrets) {
      if (await verifyStripeSignature({
        payload,
        signatureHeader: signature,
        webhookSecret,
        now: now(),
      })) {
        signatureVerified = true;
        break;
      }
    }
    if (!signatureVerified) return jsonResponse(400, { error: "invalid_signature" });

    let event;
    try {
      event = JSON.parse(payload);
    } catch {
      return jsonResponse(400, { error: "invalid_payload" });
    }
    const facts = mapStripeTestEvent(event);
    if (!facts) return jsonResponse(400, { error: "unsupported_or_live_event" });
    if (facts.ignored) return jsonResponse(200, { received: true, ignored: true });

    try {
      const payloadHash = await sha256Hex(payload);
      if (facts.eventType === "creator_wallet_balance_available") {
        if (!config.withdrawalEnabled) {
          return jsonResponse(200, { received: true, ignored: true });
        }
        const payoutsStarted = await startAvailableCreatorPayouts({
          config, accountID: facts.connectedAccountID, fetcher,
        });
        return jsonResponse(200, { received: true, payouts_started: payoutsStarted });
      }
      const result = facts.eventType === "funds_received"
        ? await callPaymentReducer({ config, facts, payloadHash, fetcher })
        : facts.eventType === "creator_wallet_payout"
          ? await callCreatorWalletPayoutReducer({ config, facts, payloadHash, fetcher })
          : await callPaymentAdjustmentReducer({ config, facts, payloadHash, fetcher });
      if (result.ignored === true) return jsonResponse(200, { received: true, ignored: true });
      return jsonResponse(200, { received: true, duplicate: result.duplicate === true });
    } catch {
      // A 5xx prompts Stripe's retry; reducer-level unique event IDs and payload
      // hashes make an ambiguous commit safe to retry.
      return jsonResponse(503, { error: "payment_event_unavailable" });
    }
  };
}
