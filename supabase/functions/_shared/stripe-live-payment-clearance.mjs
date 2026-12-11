import {
  configuredServiceKey, envValue, jsonResponse, readBoundedPayload, serviceHeaders, sha256Hex,
} from "./stripe-webhook-transport.mjs";

const productionHost = "hecmarjdbxnconcipnxp.supabase.co";
const batchLimit = 5;
const refundLimit = 25;
const uuidPattern = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const chargePattern = /^ch_[A-Za-z0-9]+$/;

function matchesPattern(value, pattern) {
  return typeof value === "string" && pattern.test(value);
}

function configuration(env, workerSecret) {
  if (envValue(env, "COSIGN_STRIPE_LIVE_CLEARANCE_ENABLED") !== "true"
      || envValue(env, "COSIGN_STRIPE_LIVE_CLEARANCE_MODE") !== "live"
      || envValue(env, "COSIGN_BACKEND_ENV") !== "production") return null;

  const serviceKey = configuredServiceKey(env);
  const stripeKey = envValue(env, "STRIPE_LIVE_CLEARANCE_SECRET_KEY");
  if (!serviceKey || !/^rk_live_[A-Za-z0-9]+$/.test(stripeKey)
      || workerSecret === serviceKey || workerSecret === stripeKey) return null;

  try {
    const url = new URL(envValue(env, "SUPABASE_URL"));
    if (url.protocol !== "https:" || url.hostname !== productionHost || url.username
        || url.password || url.port || url.pathname !== "/" || url.search || url.hash) return null;
    return {
      supabaseURL: url.origin, serviceKey, stripeKey,
      partialRefundEnabled: envValue(env, "COSIGN_STRIPE_LIVE_PARTIAL_REFUND_CLEARANCE_ENABLED") === "true",
    };
  } catch {
    return null;
  }
}

async function matchesWorkerSecret(supplied, expected) {
  if (expected.length < 32 || supplied.length > 4096) return false;
  const [left, right] = await Promise.all([sha256Hex(supplied), sha256Hex(expected)]);
  let difference = 0;
  for (let index = 0; index < left.length; index += 1) {
    difference |= left.charCodeAt(index) ^ right.charCodeAt(index);
  }
  return difference === 0;
}

function isCandidate(row) {
  return matchesPattern(row?.obligation_id, uuidPattern)
    && matchesPattern(row.quote_id, uuidPattern)
    && matchesPattern(row.payment_intent_id, /^pi_[A-Za-z0-9]+$/)
    && matchesPattern(row.charge_id, chargePattern)
    && matchesPattern(row.currency_code, /^[A-Za-z]{3}$/)
    && Number.isSafeInteger(row.brand_total_minor) && row.brand_total_minor > 0
    && row.brand_total_minor <= 99_999_999
    && Number.isSafeInteger(row.creator_amount_minor) && row.creator_amount_minor > 0
    && row.creator_amount_minor <= row.brand_total_minor;
}

async function backendRPC(fetcher, config, name, body) {
  const response = await fetcher(`${config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: serviceHeaders(config),
    body: JSON.stringify(body),
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) throw new Error("Clearance RPC unavailable");
  return await response.json();
}

function reviewAllowsClearance(review, row) {
  if (review == null) return true;
  if (review.object !== "review" || !matchesPattern(review.id, /^prv_[A-Za-z0-9]+$/)
      || review.livemode !== true || typeof review.open !== "boolean"
      || (review.open ? review.closed_reason !== null
        : typeof review.closed_reason !== "string" || review.closed_reason.length === 0)
      || (review.charge != null && review.charge !== row.charge_id)
      || (review.payment_intent != null && review.payment_intent !== row.payment_intent_id)
      || (review.charge !== row.charge_id && review.payment_intent !== row.payment_intent_id)) {
    throw new Error("Unexpected Stripe Radar review");
  }
  return !review.open && review.closed_reason === "approved";
}

function clearanceProof(charge, row, checkedAt, refundedGrossMinor) {
  const currency = row.currency_code.toLowerCase();
  if (charge?.object !== "charge" || charge.id !== row.charge_id || charge.livemode !== true
      || charge.payment_intent !== row.payment_intent_id || charge.amount !== row.brand_total_minor
      || charge.currency !== currency || charge.transfer_data != null
      || charge.application_fee_amount != null || charge.on_behalf_of != null
      || charge.source_transfer != null || charge.transfer != null || charge.destination != null) {
    throw new Error("Unexpected Stripe Charge");
  }

  const reviewApproved = reviewAllowsClearance(charge.review, row);

  if (charge.status !== "succeeded" || charge.paid !== true || charge.captured !== true
      || charge.amount_captured !== row.brand_total_minor || charge.refunded !== false
      || charge.amount_refunded !== refundedGrossMinor || charge.disputed !== false || !reviewApproved) return null;

  const balance = charge.balance_transaction;
  if (balance == null) return null;
  if (balance.object !== "balance_transaction" || !matchesPattern(balance.id, /^txn_[A-Za-z0-9]+$/)
      || balance.source !== row.charge_id || balance.type !== "charge"
      || (balance.balance_type !== undefined && balance.balance_type !== "payments")
      || balance.currency !== currency || balance.exchange_rate != null
      || balance.amount !== row.brand_total_minor || !Number.isSafeInteger(balance.fee) || balance.fee < 0
      || balance.fee > balance.amount
      || !Number.isSafeInteger(balance.net) || balance.net !== balance.amount - balance.fee) {
    throw new Error("Unexpected Stripe balance transaction");
  }

  const availableAt = new Date(balance.available_on * 1000);
  if (!Number.isSafeInteger(balance.available_on) || balance.available_on <= 0
      || !Number.isFinite(availableAt.getTime())
      || !Number.isSafeInteger(checkedAt) || !Number.isFinite(new Date(checkedAt).getTime())) {
    throw new Error("Invalid clearance timestamp");
  }
  if (balance.status !== "available" || availableAt.getTime() > checkedAt
      || balance.net < row.creator_amount_minor) return null;

  return {
    p_quote_id: row.quote_id,
    p_charge_id: row.charge_id,
    p_balance_transaction_id: balance.id,
    p_gross_minor: balance.amount,
    p_fee_minor: balance.fee,
    p_net_minor: balance.net,
    p_currency_code: currency.toUpperCase(),
    p_available_at: availableAt.toISOString(),
    p_checked_at: new Date(checkedAt).toISOString(),
  };
}

function refundProof(refund, row, checkedAt) {
  const currency = row.currency_code.toLowerCase();
  if (refund?.object !== "refund" || !matchesPattern(refund.id, /^re_[A-Za-z0-9]+$/)
      || (Object.hasOwn(refund, "livemode") && refund.livemode !== true)
      || refund.charge !== row.charge_id || refund.payment_intent !== row.payment_intent_id
      || refund.currency !== currency || refund.source_transfer_reversal != null || refund.transfer_reversal != null
      || !Number.isSafeInteger(refund.amount) || refund.amount <= 0 || refund.amount > row.refunded_gross_minor) {
    throw new Error("Unexpected Stripe Refund");
  }
  if (refund.status !== "succeeded" || refund.balance_transaction == null) return null;
  const balance = refund.balance_transaction;
  // Only card refunds belong to the original card-charge balance. The reporting
  // category rules out a separate partial-capture reversal.
  if (balance.object !== "balance_transaction" || !matchesPattern(balance.id, /^txn_[A-Za-z0-9]+$/)
      || balance.source !== refund.id || balance.type !== "refund" || balance.reporting_category !== "refund"
      || (balance.balance_type !== undefined && balance.balance_type !== "payments")
      || balance.currency !== currency || balance.exchange_rate != null || balance.amount !== -refund.amount
      || !Number.isSafeInteger(balance.fee) || !Number.isSafeInteger(balance.net)
      || balance.net >= 0 || balance.amount - balance.fee !== balance.net) {
    throw new Error("Unexpected Stripe refund balance transaction");
  }
  const availableAt = new Date(balance.available_on * 1000);
  if (!Number.isSafeInteger(balance.available_on) || balance.available_on <= 0
      || !Number.isFinite(availableAt.getTime())
      || !["available", "pending"].includes(balance.status)) throw new Error("Invalid Stripe refund availability");
  if (balance.status !== "available" || availableAt.getTime() > checkedAt) return null;

  return {
    refund_id: refund.id,
    balance_transaction_id: balance.id,
    gross_minor: refund.amount,
    net_debit_minor: -balance.net,
    available_at: availableAt.toISOString(),
  };
}

function partialRefundProof(list, row, checkedAt, original) {
  if (list?.object !== "list" || list.has_more !== false || !Array.isArray(list.data)
      || list.data.length > refundLimit) throw new Error("Incomplete Stripe refund list");
  const refunds = [];
  const seenRefunds = new Set();
  const seenBalances = new Set([original.p_balance_transaction_id]);
  let gross = 0;
  let netDebits = 0;
  for (const rowRefund of list.data) {
    const refund = refundProof(rowRefund, row, checkedAt);
    if (!refund) return null;
    if (seenRefunds.has(refund.refund_id) || seenBalances.has(refund.balance_transaction_id)) {
      throw new Error("Duplicate Stripe refund proof");
    }
    seenRefunds.add(refund.refund_id);
    seenBalances.add(refund.balance_transaction_id);
    gross += refund.gross_minor;
    netDebits += refund.net_debit_minor;
    if (!Number.isSafeInteger(netDebits) || gross > row.refunded_gross_minor) return null;
    refunds.push(refund);
  }
  return gross === row.refunded_gross_minor && netDebits < original.p_net_minor ? refunds : null;
}

async function readStripePayload(fetcher, config, stripeURL) {
  const response = await fetcher(stripeURL.href, {
    method: "GET",
    headers: { Authorization: `Bearer ${config.stripeKey}` },
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) throw new Error("Stripe clearance evidence unavailable");
  const { payload } = await readBoundedPayload(response);
  if (typeof payload !== "string") throw new Error("Invalid Stripe response");
  return payload;
}

async function processCandidate(fetcher, config, row, now, partialRefund) {
  const stripeURL = new URL(`https://api.stripe.com/v1/charges/${row.charge_id}`);
  stripeURL.searchParams.append("expand[]", "balance_transaction");
  stripeURL.searchParams.append("expand[]", "review");
  const payload = await readStripePayload(fetcher, config, stripeURL);
  const proof = clearanceProof(JSON.parse(payload), row, now(), partialRefund ? row.refunded_gross_minor : 0);
  if (!proof) return "deferred";

  let rpc = "apply_verified_stripe_live_payment_clearance";
  let evidence = proof;
  let hashedPayload = payload;
  if (partialRefund) {
    const refundsURL = new URL("https://api.stripe.com/v1/refunds");
    refundsURL.searchParams.set("charge", row.charge_id);
    refundsURL.searchParams.set("limit", String(refundLimit));
    refundsURL.searchParams.append("expand[]", "data.balance_transaction");
    const refundsPayload = await readStripePayload(fetcher, config, refundsURL);
    const checkedAt = now();
    if (!Number.isSafeInteger(checkedAt) || !Number.isFinite(new Date(checkedAt).getTime())
        || checkedAt < Date.parse(proof.p_checked_at)) throw new Error("Invalid refund clearance timestamp");
    const refunds = partialRefundProof(JSON.parse(refundsPayload), row, checkedAt, proof);
    if (!refunds) return "deferred";
    rpc = "apply_verified_stripe_live_partial_refund_clearance";
    evidence = { ...proof, p_checked_at: new Date(checkedAt).toISOString(), p_refunds: refunds };
    // JSON framing preserves each raw response separately with no ambiguous delimiter.
    hashedPayload = JSON.stringify([payload, refundsPayload]);
  }
  const receipt = await backendRPC(fetcher, config, rpc, { ...evidence, p_payload_sha256: await sha256Hex(hashedPayload) });
  const result = Array.isArray(receipt) && receipt.length === 1 ? receipt[0] : null;
  if (result?.obligation_id !== row.obligation_id || result.funding_status !== "cleared"
      || !Number.isSafeInteger(result.payment_version) || result.payment_version < 1
      || typeof result.duplicate !== "boolean") throw new Error("Invalid clearance receipt");
  return "cleared";
}

function validateBatch(rows, limit, isPartial, prior = []) {
  if (!Array.isArray(rows) || rows.length > limit || !rows.every(isCandidate)) {
    throw new Error("Invalid clearance batch");
  }
  if (isPartial && !rows.every((row) => Number.isSafeInteger(row.refunded_gross_minor)
      && row.refunded_gross_minor > 0 && row.refunded_gross_minor < row.brand_total_minor)) {
    throw new Error("Invalid partial refund clearance batch");
  }
  const all = prior.concat(rows);
  if (["obligation_id", "quote_id", "charge_id", "payment_intent_id"].some(
    (key) => new Set(all.map((row) => row[key])).size !== all.length,
  )) throw new Error("Duplicate clearance candidates");
  return rows;
}

export function createStripeLivePaymentClearanceHandler({ env, fetcher = fetch, now = () => Date.now() }) {
  return async function handleStripeLivePaymentClearance(request) {
    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    if (request.headers.has("origin")) return jsonResponse(403, { error: "forbidden" });

    const workerSecret = envValue(env, "STRIPE_LIVE_CLEARANCE_WORKER_SECRET");
    const supplied = /^Bearer\s+(.+)$/i.exec(request.headers.get("authorization") ?? "")?.[1] ?? "";
    if (!await matchesWorkerSecret(supplied, workerSecret)) return jsonResponse(401, { error: "unauthorized" });

    const config = configuration(env, workerSecret);
    if (!config) return jsonResponse(503, { error: "clearance_not_configured" });

    let rows;
    try {
      const limit = config.partialRefundEnabled ? batchLimit - 1 : batchLimit;
      rows = validateBatch(
        await backendRPC(fetcher, config, "claim_stripe_live_payment_clearance", { p_limit: limit }),
        limit, false,
      );
    } catch {
      return jsonResponse(503, { error: "clearance_unavailable" });
    }

    let partial = [];
    let partialClaimFailed = false;
    if (config.partialRefundEnabled) {
      try {
        const limit = batchLimit - rows.length;
        partial = validateBatch(await backendRPC(
          fetcher, config, "claim_stripe_live_partial_refund_clearance", { p_limit: limit },
        ), limit, true, rows);
      } catch {
        partialClaimFailed = true;
      }
    }

    const counts = { claimed: rows.length + partial.length, cleared: 0, deferred: 0, failed: 0 };
    const recordResult = async (row, partialRefund) => {
      try {
        counts[await processCandidate(fetcher, config, row, now, partialRefund)] += 1;
      } catch {
        counts.failed += 1;
      }
    };
    await Promise.all([...rows.map((row) => recordResult(row, false)), ...partial.map((row) => recordResult(row, true))]);
    return jsonResponse(counts.failed > 0 || partialClaimFailed ? 503 : 200, counts);
  };
}
