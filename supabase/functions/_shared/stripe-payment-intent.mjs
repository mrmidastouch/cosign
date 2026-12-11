import { stripeLiveWebhookConfiguration } from "./stripe-live-webhook.mjs";

const stripePaymentIntentURL = "https://api.stripe.com/v1/payment_intents";
const maximumRequestBytes = 8 * 1024;
const safeRetryWindowMs = 20 * 60 * 60 * 1000;
const uuidPattern = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const paymentIntentPattern = /^pi_[A-Za-z0-9]+$/;
const paymentIntentClientSecretPattern = /^pi_[A-Za-z0-9]+_secret_[A-Za-z0-9_]+$/;
const collectionStatuses = new Set(["requires_payment_method", "requires_action"]);

const testProfile = {
  mode: "test",
  environment: "staging",
  host: "uezrfdruqotvwzlzglqi.supabase.co",
  idempotencyKeyPattern: /^cosign_staging_pi_[0-9a-f-]{36}$/,
};

const liveProfile = {
  mode: "live",
  environment: "production",
  host: "hecmarjdbxnconcipnxp.supabase.co",
  idempotencyKeyPattern: /^cosign_live_pi_[0-9a-f-]{36}$/,
};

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

function validStripeSecret(value, mode) {
  return new RegExp(`^(?:sk|rk)_${mode}_`).test(value)
    && value.length >= 24 && /^[\x21-\x7e]+$/.test(value);
}

function targetAllowed(profile, { enabled, mode, backendEnvironment, supabaseURL }) {
  if (enabled !== "true" || mode !== profile.mode || backendEnvironment !== profile.environment
      || typeof supabaseURL !== "string") return false;
  try {
    const parsed = new URL(supabaseURL);
    return parsed.protocol === "https:" && parsed.hostname === profile.host
      && !parsed.username && !parsed.password && !parsed.port
      && parsed.pathname === "/" && !parsed.search && !parsed.hash;
  } catch {
    return false;
  }
}

export function stripeTestPaymentIntentTargetAllowed(settings) {
  return targetAllowed(testProfile, settings);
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

async function readRequestBody(request, mode) {
  const contentLength = request.headers.get("content-length");
  if (contentLength !== null && Number.isFinite(Number(contentLength))
      && Number(contentLength) > maximumRequestBytes) return { tooLarge: true };
  let body;
  try { body = await request.text(); }
  catch { return { invalid: true }; }
  if (new TextEncoder().encode(body).byteLength > maximumRequestBytes) return { tooLarge: true };
  try {
    const value = JSON.parse(body);
    if (!value || typeof value !== "object" || Array.isArray(value)
        || typeof value.obligation_id !== "string" || !uuidPattern.test(value.obligation_id)) {
      return { invalid: true };
    }
    const keys = Object.keys(value);
    if (keys.some((key) => ![
      "obligation_id", "action", "expected_quote_id", "expected_payment_intent_id",
    ].includes(key))) {
      return { invalid: true };
    }
    if (Object.hasOwn(value, "action")
        && value.action !== "prepare" && value.action !== "collect") {
      return { invalid: true };
    }
    const action = value.action ?? "prepare";
    const verifyingReview = Object.hasOwn(value, "expected_quote_id")
      || Object.hasOwn(value, "expected_payment_intent_id");
    if (verifyingReview && ((action === "prepare" && mode !== "test")
        || typeof value.expected_quote_id !== "string" || !uuidPattern.test(value.expected_quote_id)
        || typeof value.expected_payment_intent_id !== "string"
        || !paymentIntentPattern.test(value.expected_payment_intent_id))) {
      return { invalid: true };
    }
    return {
      obligationID: value.obligation_id.toLowerCase(),
      action,
      expectedQuoteID: verifyingReview ? value.expected_quote_id.toLowerCase() : null,
      expectedPaymentIntentID: verifyingReview ? value.expected_payment_intent_id : null,
    };
  } catch {
    return { invalid: true };
  }
}

function runtimeConfig(env, profile) {
  const providerPrefix = `STRIPE_${profile.mode.toUpperCase()}`;
  const paymentIntentPrefix = `COSIGN_${providerPrefix}_PAYMENT_INTENT`;
  const supabaseURL = envValue(env, "SUPABASE_URL");
  if (!targetAllowed(profile, {
    enabled: envValue(env, `${paymentIntentPrefix}_ENABLED`),
    mode: envValue(env, `${paymentIntentPrefix}_MODE`),
    backendEnvironment: envValue(env, "COSIGN_BACKEND_ENV"),
    supabaseURL,
  })) return { disabled: true };

  const publishableKey = keyFromEnvironment(
    env, "SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY",
  );
  const serviceKey = keyFromEnvironment(
    env, "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY",
  );
  const stripeSecret = envValue(env, `${providerPrefix}_SECRET_KEY`);
  if (!publishableKey || !serviceKey || !validStripeSecret(stripeSecret, profile.mode)) {
    return { configurationError: true };
  }
  const stripePublishableKey = envValue(env, `${providerPrefix}_PUBLISHABLE_KEY`);
  const publishableKeyPattern = new RegExp(`^pk_${profile.mode}_[A-Za-z0-9]+$`);
  return {
    mode: profile.mode,
    livemode: profile.mode === "live",
    supabaseURL: new URL(supabaseURL).origin,
    publishableKey,
    serviceKey,
    stripeSecret,
    stripePublishableKey: publishableKeyPattern.test(stripePublishableKey)
      ? stripePublishableKey : null,
    collectionEnabled: envValue(env, `COSIGN_${providerPrefix}_PAYMENT_COLLECTION_ENABLED`) === "true"
      && (profile.mode !== "live" || stripeLiveWebhookConfiguration(env) !== null),
  };
}

function bearerToken(request) {
  const header = request.headers.get("authorization") ?? "";
  if (header.length > 8192) return null;
  const match = /^Bearer\s+([^\s]+)$/i.exec(header);
  return match?.[1] ?? null;
}

async function verifiedUser({ config, accessToken, fetcher }) {
  const response = await fetcher(`${config.supabaseURL}/auth/v1/user`, {
    method: "GET",
    redirect: "error",
    headers: {
      apikey: config.publishableKey,
      Authorization: `Bearer ${accessToken}`,
    },
    signal: AbortSignal.timeout(10_000),
  });
  const user = await response.json().catch(() => null);
  if (!response.ok || !uuidPattern.test(user?.id ?? "")) return null;
  return user.id;
}

async function callRPC({ config, name, body, bearer, fetcher, serviceRole = false }) {
  const key = serviceRole ? config.serviceKey : config.publishableKey;
  const headers = supabaseHeaders(key, serviceRole
    ? (key.startsWith("sb_secret_") ? null : key)
    : bearer);
  const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    redirect: "error",
    headers,
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(10_000),
  });
  const value = await response.json().catch(() => null);
  if (!response.ok || !Array.isArray(value) || value.length !== 1) {
    return {
      value: null,
      failure: {
        status: response.status,
        code: typeof value?.code === "string" ? value.code : "",
        message: typeof value?.message === "string" ? value.message : "",
      },
    };
  }
  return { value: value[0], failure: null };
}

function reservationFailureResponse(failure, mode) {
  const message = failure?.message ?? "";
  if (message.includes("brand_payment_permission_required")) {
    return jsonResponse(403, { error: "brand_payment_permission_required" });
  }
  if (message.includes("brand_business_verification_required")) {
    return jsonResponse(409, { error: "brand_business_verification_required" });
  }
  if (message.includes("stripe_test_payment_fee_quote_requires_reconciliation")) {
    return jsonResponse(409, { error: "payment_intent_needs_reconciliation" });
  }
  if (message === "stripe_live_payment_review_changed") {
    return jsonResponse(409, { error: "live_payment_review_changed" });
  }
  if (mode === "live") {
    if (message === "stripe_live_payment_capture_not_configured") {
      return jsonResponse(503, { error: "live_payment_collection_unavailable" });
    }
    if (message === "deal_payment_brand_unavailable") {
      return jsonResponse(404, { error: "payment_intent_unavailable" });
    }
    if (message === "payment_cycle_not_due" || message === "payment_cycle_work_not_approved") {
      return jsonResponse(409, { error: message });
    }
  }
  if ([
    `stripe_${mode}_payment_intent_unavailable`,
    `stripe_${mode}_payment_intent_not_available`,
    `stripe_${mode}_payment_intent_terms_mismatch`,
    "deal_payment_signed_contract_required",
  ].some((code) => message.includes(code))) {
    return jsonResponse(409, { error: "payment_intent_unavailable" });
  }
  return jsonResponse(503, { error: `${mode}_payment_quote_unavailable` });
}

function validReservation(value, expectedObligationID, profile) {
  return value && value.obligation_id === expectedObligationID
    && Number.isSafeInteger(value.contract_version) && value.contract_version > 0
    && Number.isSafeInteger(value.amount_minor) && value.amount_minor > 0
    && value.amount_minor <= 99_999_999
    && typeof value.currency_code === "string" && /^[A-Z]{3}$/.test(value.currency_code)
    && typeof value.idempotency_key === "string"
    && profile.idempotencyKeyPattern.test(value.idempotency_key)
    && typeof value.quote_id === "string" && uuidPattern.test(value.quote_id)
    && Number.isSafeInteger(value.cosign_fee_minor) && value.cosign_fee_minor >= 0
    && Number.isSafeInteger(value.stripe_processing_fee_minor)
    && value.stripe_processing_fee_minor >= 0
    && Number.isSafeInteger(value.brand_total_minor)
    && value.brand_total_minor > 0 && value.brand_total_minor <= 99_999_999
    && value.brand_total_minor === value.amount_minor + value.cosign_fee_minor
      + value.stripe_processing_fee_minor
    && typeof value.fee_schedule_reference === "string"
    && value.fee_schedule_reference.trim() === value.fee_schedule_reference
    && value.fee_schedule_reference.length >= 4
    && value.fee_schedule_reference.length <= 200
    && ((value.payment_intent_id === null && value.payment_intent_status === null)
      || (typeof value.payment_intent_id === "string"
        && paymentIntentPattern.test(value.payment_intent_id)
        && value.payment_intent_status === "requires_payment_method"))
    && typeof value.created_at === "string"
    && Number.isFinite(Date.parse(value.created_at));
}

function matchesStripeIntent(value, reservation, config) {
  return value && value.object === "payment_intent"
    && typeof value.id === "string" && paymentIntentPattern.test(value.id)
    && Number.isSafeInteger(value.amount) && value.amount === reservation.brand_total_minor
    && typeof value.currency === "string"
    && value.currency === reservation.currency_code.toLowerCase()
    && value.livemode === config.livemode
    && value.metadata?.cosign_obligation_id === reservation.obligation_id
    && value.metadata?.cosign_contract_version === String(reservation.contract_version)
    && value.metadata?.cosign_payment_quote_id === reservation.quote_id;
}

async function createStripeIntent(config, reservation, fetcher) {
  const params = new URLSearchParams();
  params.set("amount", String(reservation.brand_total_minor));
  params.set("currency", reservation.currency_code.toLowerCase());
  params.append("payment_method_types[]", "card");
  params.set("metadata[cosign_obligation_id]", reservation.obligation_id);
  params.set("metadata[cosign_contract_version]", String(reservation.contract_version));
  params.set("metadata[cosign_payment_quote_id]", reservation.quote_id);

  const response = await fetcher(stripePaymentIntentURL, {
    method: "POST",
    redirect: "error",
    headers: {
      Authorization: `Bearer ${config.stripeSecret}`,
      "Content-Type": "application/x-www-form-urlencoded",
      "Idempotency-Key": reservation.idempotency_key,
    },
    body: params.toString(),
    signal: AbortSignal.timeout(15_000),
  });
  const value = await response.json().catch(() => null);
  if (!response.ok || !matchesStripeIntent(value, reservation, config)
      || value.status !== "requires_payment_method") return null;
  return value;
}

async function retrieveStripeIntent(config, paymentIntentID, fetcher) {
  if (!paymentIntentPattern.test(paymentIntentID)) return null;
  const response = await fetcher(
    `${stripePaymentIntentURL}/${encodeURIComponent(paymentIntentID)}`,
    {
      method: "GET",
      redirect: "error",
      headers: { Authorization: `Bearer ${config.stripeSecret}` },
      signal: AbortSignal.timeout(15_000),
    },
  );
  const value = await response.json().catch(() => null);
  return response.ok ? value : null;
}

function validBoundIntentForCollection(value, reservation, config) {
  return matchesStripeIntent(value, reservation, config)
    && value.id === reservation.payment_intent_id
    && collectionStatuses.has(value.status)
    && typeof value.client_secret === "string"
    && paymentIntentClientSecretPattern.test(value.client_secret)
    && value.client_secret.startsWith(`${value.id}_secret_`);
}

function paymentResponseFields(config, reservation, paymentIntentID, status) {
  return {
    ok: true,
    mode: config.mode,
    obligation_id: reservation.obligation_id,
    payment_intent_id: paymentIntentID,
    quote_id: reservation.quote_id,
    status,
    amount_minor: reservation.amount_minor,
    cosign_fee_minor: reservation.cosign_fee_minor,
    stripe_processing_fee_minor: reservation.stripe_processing_fee_minor,
    brand_total_minor: reservation.brand_total_minor,
    fee_schedule_reference: reservation.fee_schedule_reference,
    currency_code: reservation.currency_code,
  };
}

function collectionResponse(intent, reservation, config) {
  if (!validBoundIntentForCollection(intent, reservation, config)
      || !config.stripePublishableKey) {
    return jsonResponse(503, { error: `${config.mode}_payment_collection_unavailable` });
  }
  return jsonResponse(200, {
    ...paymentResponseFields(config, reservation, intent.id, intent.status),
    client_secret: intent.client_secret,
    publishable_key: config.stripePublishableKey,
  });
}

function createStripePaymentIntentHandler(profile, {
  env,
  fetcher = fetch,
  now = () => Date.now(),
}) {
  const { mode } = profile;
  return async function handleStripePaymentIntent(request) {
    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    if (!/^application\/json(?:\s*;|$)/i.test(request.headers.get("content-type") ?? "")) {
      return jsonResponse(415, { error: "application_json_required" });
    }
    const config = runtimeConfig(env, profile);
    if (config.disabled) return jsonResponse(404, { error: "not_found" });
    if (config.configurationError) return jsonResponse(503, { error: `${mode}_payments_not_configured` });

    const accessToken = bearerToken(request);
    if (!accessToken) return jsonResponse(401, { error: "unauthorized" });
    const body = await readRequestBody(request, mode);
    if (body.tooLarge) return jsonResponse(413, { error: "payload_too_large" });
    if (body.invalid || !body.obligationID || !body.action) {
      return jsonResponse(400, { error: "invalid_request" });
    }
    if (body.action === "collect" && !config.collectionEnabled) {
      return jsonResponse(404, { error: `${mode}_payment_collection_unavailable` });
    }
    if (body.action === "collect" && !config.stripePublishableKey) {
      return jsonResponse(503, { error: `${mode}_payment_collection_unavailable` });
    }

    if (config.livemode && body.action === "collect" && !body.expectedQuoteID) {
      return jsonResponse(400, { error: "live_payment_review_required" });
    }

    try {
      const userID = await verifiedUser({ config, accessToken, fetcher });
      if (!userID) return jsonResponse(401, { error: "unauthorized" });

      const quoteRequest = { p_obligation_id: body.obligationID };
      if (config.livemode && body.action === "collect") {
        quoteRequest.p_expected_quote_id = body.expectedQuoteID;
        quoteRequest.p_expected_payment_intent_id = body.expectedPaymentIntentID;
      }
      const reservationResult = await callRPC({
        config,
        name: `quote_my_stripe_${mode}_payment_intent`,
        body: quoteRequest,
        bearer: accessToken,
        fetcher,
      });
      if (reservationResult.failure) {
        return reservationFailureResponse(reservationResult.failure, mode);
      }
      const reservation = reservationResult.value;
      if (!validReservation(reservation, body.obligationID, profile)) {
        return jsonResponse(503, { error: `${mode}_payment_quote_unavailable` });
      }
      if (body.expectedQuoteID && (reservation.quote_id !== body.expectedQuoteID
          || reservation.payment_intent_id !== body.expectedPaymentIntentID)) {
        return jsonResponse(409, { error: `${mode}_payment_review_changed` });
      }

      if (reservation.payment_intent_id) {
        if (body.action === "collect") {
          const intent = await retrieveStripeIntent(
            config, reservation.payment_intent_id, fetcher,
          );
          if (!validBoundIntentForCollection(intent, reservation, config)) {
            return jsonResponse(409, { error: `${mode}_payment_not_collectable` });
          }
          return collectionResponse(intent, reservation, config);
        }
        return jsonResponse(200, paymentResponseFields(
          config, reservation, reservation.payment_intent_id, reservation.payment_intent_status,
        ));
      }

      if (now() - Date.parse(reservation.created_at) >= safeRetryWindowMs) {
        return jsonResponse(409, { error: "payment_intent_needs_reconciliation" });
      }

      const intent = await createStripeIntent(config, reservation, fetcher);
      if (!intent) return jsonResponse(503, { error: "payment_intent_creation_unavailable" });

      const bindingResult = await callRPC({
        config,
        name: `bind_stripe_${mode}_payment_intent_fee_quote`,
        serviceRole: true,
        fetcher,
        body: {
          p_obligation_id: reservation.obligation_id,
          p_quote_id: reservation.quote_id,
          p_payment_intent_id: intent.id,
          p_charge_amount_minor: intent.amount,
          p_currency_code: intent.currency.toUpperCase(),
          p_payment_intent_status: intent.status,
          p_livemode: intent.livemode,
          p_metadata_obligation_id: intent.metadata.cosign_obligation_id,
          p_metadata_contract_version: Number(intent.metadata.cosign_contract_version),
          p_metadata_quote_id: intent.metadata.cosign_payment_quote_id,
        },
      });
      const bound = bindingResult.value;
      if (!bound || bound.obligation_id !== reservation.obligation_id
          || bound.payment_intent_id !== intent.id
          || bound.payment_intent_status !== intent.status
          || bound.amount_minor !== reservation.amount_minor
          || bound.currency_code !== reservation.currency_code
          || bound.quote_id !== reservation.quote_id
          || bound.cosign_fee_minor !== reservation.cosign_fee_minor
          || bound.stripe_processing_fee_minor !== reservation.stripe_processing_fee_minor
          || bound.brand_total_minor !== reservation.brand_total_minor
          || bound.fee_schedule_reference !== reservation.fee_schedule_reference) {
        return jsonResponse(503, { error: "payment_intent_binding_unavailable" });
      }

      if (body.action === "collect") {
        // The reservation returned by begin_* is intentionally unbound. Use
        // the server-confirmed binding result for this first collection call;
        // subsequent calls receive the same ID from the reservation RPC.
        return collectionResponse(intent, {
          ...reservation,
          payment_intent_id: bound.payment_intent_id,
        }, config);
      }

      // Preparation returns only the server-verified quote and binding.
      return jsonResponse(201, paymentResponseFields(
        config, reservation, bound.payment_intent_id, bound.payment_intent_status,
      ));
    } catch {
      return jsonResponse(503, { error: "payment_intent_service_unavailable" });
    }
  };
}

export function createStripeTestPaymentIntentHandler(options) {
  return createStripePaymentIntentHandler(testProfile, options);
}

export function createStripeLivePaymentIntentHandler(options) {
  return createStripePaymentIntentHandler(liveProfile, options);
}
