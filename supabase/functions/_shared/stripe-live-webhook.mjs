import {
  configuredServiceKey, envValue, isWebhookSecret, jsonResponse, maximumBodyBytes,
  readBoundedPayload, serviceHeaders, sha256Hex, verifyStripeSignature,
} from "./stripe-webhook-transport.mjs";

const productionHost = "hecmarjdbxnconcipnxp.supabase.co";
const uuidPattern = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const eventPattern = /^evt_[A-Za-z0-9]+$/;
const intentPattern = /^pi_[A-Za-z0-9]+$/;
const chargePattern = /^ch_[A-Za-z0-9]+$/;
const refundPattern = /^re_[A-Za-z0-9]+$/;
const disputePattern = /^(?:dp|du)_[A-Za-z0-9]+$/;
const disputeEventPrefix = "charge.dispute.";
const disputeEvents = new Set(["created", "updated", "funds_withdrawn", "funds_reinstated", "closed"]);
const formalDisputeStatuses = new Set([
  "needs_response", "under_review", "appeal_needs_response", "appeal_under_review", "won", "lost",
]);
const informalDisputeStatuses = new Set([
  "warning_needs_response", "warning_under_review", "warning_closed", "prevented",
]);

export function stripeLiveWebhookConfiguration(env) {
  if (envValue(env, "COSIGN_STRIPE_LIVE_WEBHOOK_ENABLED") !== "true"
      || envValue(env, "COSIGN_STRIPE_LIVE_WEBHOOK_MODE") !== "live"
      || envValue(env, "COSIGN_BACKEND_ENV") !== "production") return null;

  const serviceKey = configuredServiceKey(env);
  const webhookSecret = envValue(env, "STRIPE_LIVE_WEBHOOK_SECRET");
  if (!serviceKey || !isWebhookSecret(webhookSecret)) return null;

  try {
    const url = new URL(envValue(env, "SUPABASE_URL"));
    if (url.protocol !== "https:" || url.hostname !== productionHost || url.username
        || url.password || url.port || url.pathname !== "/" || url.search || url.hash) return null;
    return {
      supabaseURL: url.origin, serviceKey, webhookSecret,
      disputeHoldsEnabled: envValue(env, "COSIGN_STRIPE_LIVE_DISPUTE_HOLDS_ENABLED") === "true",
    };
  } catch {
    return null;
  }
}

function mapCaptureEvent(event) {
  const intent = event.data?.object;
  if (intent?.object !== "payment_intent" || intent.livemode !== true || intent.status !== "succeeded") {
    return null;
  }
  const { cosign_obligation_id: obligationID, cosign_payment_quote_id: quoteID,
    cosign_contract_version: version } = intent.metadata ?? {};
  if (obligationID == null && quoteID == null && version == null) return { ignored: true };

  // A PaymentIntent on the platform account paid the full amount in its quote.
  // An expanded latest_charge is optional in the Stripe response.
  const chargeID = typeof intent.latest_charge === "string"
    ? intent.latest_charge : intent.latest_charge?.id;
  const occurredAt = new Date(event.created * 1000);
  if (typeof obligationID !== "string" || !uuidPattern.test(obligationID)
      || typeof quoteID !== "string" || !uuidPattern.test(quoteID)
      || typeof version !== "string" || !/^[1-9][0-9]{0,9}$/.test(version)
      || Number(version) > 2147483647
      || typeof intent.id !== "string" || !intentPattern.test(intent.id)
      || typeof chargeID !== "string" || !chargePattern.test(chargeID)
      || typeof intent.currency !== "string" || !/^[a-z]{3}$/.test(intent.currency)
      || !Number.isSafeInteger(intent.amount_received) || intent.amount_received <= 0
      || intent.amount_received > 99_999_999 || intent.amount_received !== intent.amount
      || intent.transfer_data != null || intent.on_behalf_of != null || intent.application_fee_amount != null
      || !Number.isFinite(occurredAt.getTime())) return null;

  return {
    p_obligation_id: obligationID.toLowerCase(),
    p_quote_id: quoteID.toLowerCase(),
    p_payment_intent_id: intent.id,
    p_charge_id: chargeID,
    p_contract_version: Number(version),
    p_provider_event_id: event.id,
    p_occurred_at: occurredAt.toISOString(),
    p_charge_amount_minor: intent.amount_received,
    p_currency_code: intent.currency.toUpperCase(),
  };
}

function expandableID(value) {
  return typeof value === "string" ? value : value?.id;
}

function adjustmentEvidence(event, adjustment, adjustmentPattern) {
  const chargeID = expandableID(adjustment.charge);
  const intentID = adjustment.payment_intent == null ? null : expandableID(adjustment.payment_intent);
  const occurredAt = new Date(event.created * 1000);
  if (typeof chargeID !== "string" || !chargePattern.test(chargeID)
      || (adjustment.payment_intent != null && (typeof intentID !== "string" || !intentPattern.test(intentID)))
      || typeof adjustment.id !== "string" || !adjustmentPattern.test(adjustment.id)
      || typeof adjustment.currency !== "string" || !/^[a-z]{3}$/.test(adjustment.currency)
      || !Number.isSafeInteger(adjustment.amount) || adjustment.amount <= 0 || adjustment.amount > 99_999_999
      || !Number.isFinite(occurredAt.getTime())) return null;

  return {
    p_charge_id: chargeID,
    p_payment_intent_id: intentID,
    p_occurred_at: occurredAt.toISOString(),
    p_gross_minor: adjustment.amount,
    p_currency_code: adjustment.currency.toUpperCase(),
  };
}

function mapReversalEvent(event, isRefund) {
  const adjustment = event.data?.object;
  if (adjustment?.object !== (isRefund ? "refund" : "dispute")) return null;
  // The signed envelope establishes live mode for Refunds whose object has no mode field.
  if (adjustment.livemode !== true && !(isRefund && !Object.hasOwn(adjustment, "livemode"))) return null;

  if (adjustment.status !== (isRefund ? "succeeded" : "lost")) {
    const hasStatus = typeof adjustment.status === "string" && adjustment.status.length > 0;
    return hasStatus || (isRefund && adjustment.status === null) ? { ignored: true } : null;
  }

  const evidence = adjustmentEvidence(event, adjustment, isRefund ? refundPattern : disputePattern);
  if (!evidence) return null;
  return {
    ...evidence,
    p_provider_adjustment_id: adjustment.id,
    p_event_type: isRefund ? "refund" : "chargeback",
    p_provider_event_id: event.id,
  };
}

function mapDisputeStateEvent(event, disputeEvent) {
  const dispute = event.data?.object;
  if (dispute?.object !== "dispute" || dispute.livemode !== true) return null;
  const evidence = adjustmentEvidence(event, dispute, disputePattern);
  if (!evidence) return null;
  if (informalDisputeStatuses.has(dispute.status)) return { ignored: true };
  if (!formalDisputeStatuses.has(dispute.status)) return null;
  if (disputeEvent === "closed" && dispute.status !== "won" && dispute.status !== "lost") return null;
  return {
    ...evidence,
    p_dispute_id: dispute.id,
    p_event_id: event.id,
    p_dispute_status: dispute.status,
    p_dispute_event: disputeEvent,
  };
}

function isCaptureReceipt(result, capture) {
  return result?.obligation_id === capture.p_obligation_id
    && typeof result.duplicate === "boolean"
    && Number.isSafeInteger(result.payment_version) && result.payment_version >= 2
    && (result.funding_status === "received"
      || (result.duplicate && ["cleared", "returned"].includes(result.funding_status)));
}

function isMatchedReversalReceipt(result) {
  return result?.ignored === false
    && typeof result.obligation_id === "string" && uuidPattern.test(result.obligation_id)
    && ["received", "cleared", "returned"].includes(result.funding_status)
    && typeof result.duplicate === "boolean";
}

export function createStripeLiveWebhookHandler({ env, fetcher = fetch, now = () => Date.now() }) {
  return async function handleStripeLiveWebhook(request) {
    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    if (request.headers.has("origin")) return jsonResponse(403, { error: "forbidden" });
    const config = stripeLiveWebhookConfiguration(env);
    if (!config) return jsonResponse(404, { error: "not_found" });
    const contentLength = Number(request.headers.get("content-length"));
    if (contentLength > maximumBodyBytes) return jsonResponse(413, { error: "payload_too_large" });

    const body = await readBoundedPayload(request);
    if (body.tooLarge) return jsonResponse(413, { error: "payload_too_large" });
    if (body.invalid || typeof body.payload !== "string") {
      return jsonResponse(400, { error: "invalid_payload" });
    }
    if (!await verifyStripeSignature({
      payload: body.payload,
      signatureHeader: request.headers.get("stripe-signature"),
      webhookSecret: config.webhookSecret,
      now: now(),
    })) return jsonResponse(400, { error: "invalid_signature" });

    let event;
    try {
      event = JSON.parse(body.payload);
    } catch {
      return jsonResponse(400, { error: "invalid_payload" });
    }
    if (event?.object !== "event" || event.livemode !== true || typeof event.type !== "string"
        || typeof event.id !== "string" || !eventPattern.test(event.id)
        || !Number.isSafeInteger(event.created) || event.created <= 0) {
      return jsonResponse(400, { error: "invalid_live_capture_event" });
    }

    const isCapture = event.type === "payment_intent.succeeded";
    const isRefund = event.type === "refund.created" || event.type === "refund.updated";
    const disputeEvent = event.type.startsWith(disputeEventPrefix) ? event.type.slice(disputeEventPrefix.length) : null;
    const useDisputeHolds = config.disputeHoldsEnabled && disputeEvents.has(disputeEvent);
    const isLegacyDispute = !config.disputeHoldsEnabled && disputeEvent === "closed";
    if (event.account != null || event.context != null
        || (!isCapture && !isRefund && !useDisputeHolds && !isLegacyDispute)) {
      return jsonResponse(200, { received: true, ignored: true });
    }

    let paymentEvent;
    let rpc;
    let invalidError;
    if (isCapture) {
      paymentEvent = mapCaptureEvent(event);
      rpc = "apply_verified_stripe_live_payment_succeeded_event";
      invalidError = "invalid_live_capture_event";
    } else if (useDisputeHolds) {
      paymentEvent = mapDisputeStateEvent(event, disputeEvent);
      rpc = "apply_verified_stripe_live_dispute_state";
      invalidError = "invalid_live_dispute_event";
    } else {
      paymentEvent = mapReversalEvent(event, isRefund);
      rpc = "apply_verified_stripe_live_payment_reversal";
      invalidError = "invalid_live_reversal_event";
    }
    if (!paymentEvent) return jsonResponse(400, { error: invalidError });
    if (paymentEvent.ignored) return jsonResponse(200, { received: true, ignored: true });

    try {
      const response = await fetcher(
        `${config.supabaseURL}/rest/v1/rpc/${rpc}`,
        {
          method: "POST",
          headers: serviceHeaders(config),
          redirect: "error",
          signal: AbortSignal.timeout(10_000),
          body: JSON.stringify({ ...paymentEvent, p_payload_sha256: await sha256Hex(body.payload) }),
        },
      );
      const rows = await response.json().catch(() => null);
      const result = Array.isArray(rows) && rows.length === 1 ? rows[0] : null;
      if (response.ok && !isCapture && result?.ignored === true && result.duplicate === false
          && result.obligation_id === null && result.funding_status === null) {
        return jsonResponse(200, { received: true, ignored: true });
      }
      if (response.ok && (isCapture ? isCaptureReceipt(result, paymentEvent) : isMatchedReversalReceipt(result))) {
        return jsonResponse(200, { received: true, duplicate: result.duplicate });
      }
    } catch {
      // A timeout may follow a durable commit. Stripe's retry can recover it.
    }
    return jsonResponse(503, { error: "payment_event_unavailable" });
  };
}
