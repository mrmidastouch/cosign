import {
  jsonResponse, maximumBodyBytes, readBoundedPayload, sha256Hex, verifyStripeSignature,
} from "./stripe-webhook-transport.mjs";
import {
  accountPattern, callPayoutRPC, matches, payoutPattern, payoutWebhookConfig, uuidPattern,
} from "./stripe-live-creator-payout-transport.mjs";

const eventPattern = /^evt_[A-Za-z0-9]+$/;

function payoutEvent(event) {
  if (event?.object !== "event" || event.livemode !== true || !matches(event.id, eventPattern)
      || typeof event.type !== "string" || !Number.isSafeInteger(event.created) || event.created <= 0) return null;

  if (!["payout.paid", "payout.failed", "payout.canceled"].includes(event.type)) return { ignored: true };
  const payout = event.data?.object;
  const status = event.type.slice("payout.".length);
  if (payout?.object !== "payout" || payout.livemode !== true || payout.status !== status) return null;
  const withdrawalID = payout.metadata?.cosign_withdrawal_id;
  const mode = payout.metadata?.cosign_provider_mode;
  if (withdrawalID == null && mode == null) return { ignored: true };

  const occurredAt = new Date(event.created * 1000);
  if (!matches(event.account, accountPattern) || event.context != null
      || !matches(payout.id, payoutPattern) || payout.automatic !== false || payout.method !== "standard"
      || !matches(withdrawalID, uuidPattern) || mode !== "live"
      || !Number.isSafeInteger(payout.amount) || payout.amount < 1
      || !matches(payout.currency, /^[a-z]{3}$/) || !Number.isFinite(occurredAt.getTime())) return null;

  return {
    p_provider_event_id: event.id,
    p_withdrawal_id: withdrawalID.toLowerCase(),
    p_connected_account_id: event.account,
    p_payout_id: payout.id,
    p_event_status: status,
    p_amount_minor: payout.amount,
    p_currency_code: payout.currency.toUpperCase(),
    p_occurred_at: occurredAt.toISOString(),
  };
}

export function createStripeLiveCreatorPayoutWebhookHandler({ env, fetcher = fetch, now = () => Date.now() }) {
  return async function handleStripeLiveCreatorPayoutWebhook(request) {
    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    if (request.headers.has("origin")) return jsonResponse(403, { error: "forbidden" });
    const config = payoutWebhookConfig(env);
    if (!config) return jsonResponse(404, { error: "not_found" });
    if (Number(request.headers.get("content-length")) > maximumBodyBytes) {
      return jsonResponse(413, { error: "payload_too_large" });
    }

    const { payload, tooLarge } = await readBoundedPayload(request);
    if (tooLarge) return jsonResponse(413, { error: "payload_too_large" });
    if (typeof payload !== "string") return jsonResponse(400, { error: "invalid_payload" });
    if (!await verifyStripeSignature({
      payload,
      signatureHeader: request.headers.get("stripe-signature"),
      webhookSecret: config.webhookSecret,
      now: now(),
    })) return jsonResponse(400, { error: "invalid_signature" });

    let event;
    try {
      event = payoutEvent(JSON.parse(payload));
    } catch {
      return jsonResponse(400, { error: "invalid_payload" });
    }
    if (!event) return jsonResponse(400, { error: "invalid_live_payout_event" });
    if (event.ignored) return jsonResponse(200, { received: true, ignored: true });

    try {
      const result = await callPayoutRPC({ config, fetcher }, "apply_verified_creator_wallet_live_payout_event", {
        ...event, p_payload_sha256: await sha256Hex(payload),
      });
      if (result?.accepted === true && typeof result.duplicate === "boolean") {
        return jsonResponse(200, { received: true, duplicate: result.duplicate });
      }
    } catch {
      // An event may arrive before the worker records its payout. Stripe can retry.
    }
    return jsonResponse(503, { error: "payout_event_unavailable" });
  };
}
