import { envValue, jsonResponse, readBoundedPayload, sha256Hex } from "./stripe-webhook-transport.mjs";
import { stripeLiveConnectStatusFacts, verifiedAccount } from "./stripe-live-connect-onboarding.mjs";
import {
  accountPattern, callPayoutRPC, matches, payoutPattern, payoutWebhookConfig, uuidPattern,
} from "./stripe-live-creator-payout-transport.mjs";

const stripeURL = "https://api.stripe.com/v1";
const transferPattern = /^tr_[A-Za-z0-9]+$/;
const paymentPattern = /^py_[A-Za-z0-9]+$/;
const balanceTransactionPattern = /^txn_[A-Za-z0-9]+$/;
const sourceType = "card";
const listLimit = 50;
const clockToleranceSeconds = 10;

function workerConfiguration(env) {
  const config = payoutWebhookConfig(env);
  if (!config || envValue(env, "COSIGN_STRIPE_LIVE_PAYOUT_ENABLED") !== "true") return null;
  const workerSecret = envValue(env, "STRIPE_LIVE_PAYOUT_WORKER_SECRET");
  const stripeKey = envValue(env, "STRIPE_LIVE_PAYOUT_SECRET_KEY");
  if (!/^[\x21-\x7e]{32,4096}$/.test(workerSecret) || !/^rk_live_[A-Za-z0-9]+$/.test(stripeKey)
      || [stripeKey, config.serviceKey, config.webhookSecret].includes(workerSecret)
      || stripeKey === envValue(env, "STRIPE_LIVE_CONNECT_ONBOARDING_SECRET_KEY")
      || stripeKey === envValue(env, "STRIPE_LIVE_CLEARANCE_SECRET_KEY")) return null;
  return { ...config, stripeKey, workerSecret };
}

async function authorizedBearer(request, expected) {
  const header = request.headers.get("authorization") ?? "";
  if (header.length > 4103) return false;
  const token = /^Bearer\s+(\S+)$/i.exec(header)?.[1] ?? "";
  const [left, right] = await Promise.all([sha256Hex(token), sha256Hex(expected)]);
  let difference = 0;
  for (let index = 0; index < left.length; index += 1) {
    difference |= left.charCodeAt(index) ^ right.charCodeAt(index);
  }
  return difference === 0;
}

function validClaim(row) {
  const validTimestamp = (value) => value === null
    || (typeof value === "string" && Number.isFinite(Date.parse(value)));
  const prefix = "cosign_live_connect_";
  return matches(row?.withdrawal_id, uuidPattern) && matches(row.owner_user_id, uuidPattern)
    && matches(row.lease_id, uuidPattern) && matches(row.connected_account_id, accountPattern)
    && typeof row.connect_idempotency_key === "string" && row.connect_idempotency_key.startsWith(prefix)
    && matches(row.connect_idempotency_key.slice(prefix.length), uuidPattern)
    && Number.isSafeInteger(row.payout_amount_minor) && row.payout_amount_minor > 0
    && matches(row.currency_code, /^[A-Z]{3}$/)
    && validTimestamp(row.transfer_authorized_at) && validTimestamp(row.payout_authorized_at)
    && (row.stripe_transfer_id === null || matches(row.stripe_transfer_id, transferPattern))
    && (row.stripe_transfer_id === null || row.transfer_authorized_at !== null)
    && (row.payout_authorized_at === null || row.stripe_transfer_id !== null);
}

async function stripeRequest(ctx, path, { account, params, idempotencyKey } = {}) {
  const headers = { Authorization: `Bearer ${ctx.config.stripeKey}` };
  if (account) headers["Stripe-Account"] = account;
  if (params) headers["Content-Type"] = "application/x-www-form-urlencoded";
  if (idempotencyKey) headers["Idempotency-Key"] = idempotencyKey;
  const response = await ctx.fetcher(stripeURL + path, {
    method: params ? "POST" : "GET",
    headers,
    body: params?.toString(),
    redirect: "error",
    signal: AbortSignal.timeout(12_000),
  });
  if (!response.ok) throw new Error("Stripe payout service unavailable");
  const { payload } = await readBoundedPayload(response);
  if (typeof payload !== "string") throw new Error("Invalid Stripe payout response");
  return JSON.parse(payload);
}

function leaseParameters(row) {
  return { p_withdrawal_id: row.withdrawal_id, p_lease_id: row.lease_id };
}

async function authorize(ctx, row, step) {
  const approved = await callPayoutRPC(ctx, "authorize_creator_wallet_live_payout_step", {
    ...leaseParameters(row), p_step: step,
  });
  if (typeof approved !== "boolean") throw new Error("Invalid payout authorization");
  return approved;
}

async function record(ctx, row, step, providerID) {
  const name = step === "transfer" ? "record_creator_wallet_live_transfer" : "record_creator_wallet_live_payout";
  const providerIDKey = step === "transfer" ? "p_transfer_id" : "p_payout_id";
  const stored = await callPayoutRPC(ctx, name, {
    ...leaseParameters(row),
    p_connected_account_id: row.connected_account_id,
    [providerIDKey]: providerID,
    p_amount_minor: row.payout_amount_minor,
    p_currency_code: row.currency_code,
  });
  if (stored !== true) throw new Error("Worker could not record payout provider evidence");
}

async function refreshConnectStatus(ctx, row) {
  const checkedAt = new Date(ctx.now()).toISOString();
  const account = verifiedAccount(await stripeRequest(ctx, `/accounts/${row.connected_account_id}`),
    row.connect_idempotency_key, row.connected_account_id);
  const facts = stripeLiveConnectStatusFacts(account);
  const stored = await callPayoutRPC(ctx, "update_creator_stripe_live_connect_status", {
    p_creator_user_id: row.owner_user_id,
    p_stripe_account_id: row.connected_account_id,
    ...facts,
    p_checked_at: checkedAt,
  });
  if (typeof stored !== "boolean") throw new Error("Invalid Connect status persistence");
  return stored && facts.p_details_submitted && facts.p_payouts_enabled && facts.p_transfers_active
    && facts.p_currently_due_count === 0 && !facts.p_review_pending && !facts.p_restricted;
}

function payoutSettings(settings, currency) {
  const payouts = settings?.payments?.payouts;
  if (settings?.object !== "balance_settings" || typeof payouts?.schedule?.interval !== "string"
      || typeof payouts.status !== "string") throw new Error("Invalid Stripe payout settings");
  const rules = payouts.automatic_transfer_rules_by_currency;
  return {
    interval: payouts.schedule.interval,
    enabled: payouts.status === "enabled" && (rules?.[currency] == null
      || (Array.isArray(rules[currency]) && rules[currency].length === 0)),
  };
}

async function ensureManualSchedule(ctx, row, canChange) {
  const options = { account: row.connected_account_id };
  const currency = row.currency_code.toLowerCase();
  const settings = payoutSettings(await stripeRequest(ctx, "/balance_settings", options), currency);
  if (!settings.enabled) return false;
  if (settings.interval === "manual") return true;
  if (!canChange || !await authorize(ctx, row, "setup")) return false;

  const update = await stripeRequest(ctx, "/balance_settings", {
    ...options,
    params: new URLSearchParams({ "payments[payouts][schedule][interval]": "manual" }),
    idempotencyKey: `cosign_live_payout_setup_${row.withdrawal_id}`,
  });
  const updated = payoutSettings(update, currency);
  if (!updated.enabled || updated.interval !== "manual") return false;
  const confirmed = payoutSettings(await stripeRequest(ctx, "/balance_settings", options), currency);
  return confirmed.enabled && confirmed.interval === "manual";
}

function metadataMatches(object, row) {
  return object?.metadata?.cosign_withdrawal_id === row.withdrawal_id
    && object.metadata.cosign_provider_mode === "live";
}

function hasExactAmount(object, row) {
  return object?.amount === row.payout_amount_minor && object.currency === row.currency_code.toLowerCase();
}

function expandableID(value) {
  return typeof value === "string" ? value : value?.id;
}

function transferGroup(row) {
  return `cosign_live_withdrawal_${row.withdrawal_id}`;
}

function verifyTransfer(transfer, row, expectedID) {
  if (transfer?.object !== "transfer" || !matches(transfer.id, transferPattern) || transfer.livemode !== true
      || (expectedID !== null && transfer.id !== expectedID)
      || !hasExactAmount(transfer, row) || expandableID(transfer.destination) !== row.connected_account_id
      || transfer.reversed !== false || transfer.amount_reversed !== 0 || transfer.source_transaction != null
      || transfer.transfer_group !== transferGroup(row) || transfer.source_type !== sourceType
      || !metadataMatches(transfer, row)) throw new Error("Unexpected Stripe Transfer");
  return transfer;
}

function verifyPayout(payout, row) {
  if (payout?.object !== "payout" || !matches(payout.id, payoutPattern) || payout.livemode !== true
      || !hasExactAmount(payout, row) || payout.method !== "standard" || payout.automatic !== false
      || payout.source_type !== sourceType || !["pending", "in_transit", "paid", "failed", "canceled"].includes(payout.status)
      || !metadataMatches(payout, row)) throw new Error("Unexpected Stripe Payout");
  return payout;
}

function providerParams(row, otherFields = {}) {
  return new URLSearchParams({
    amount: String(row.payout_amount_minor), currency: row.currency_code.toLowerCase(),
    source_type: sourceType,
    "metadata[cosign_withdrawal_id]": row.withdrawal_id,
    "metadata[cosign_provider_mode]": "live",
    ...otherFields,
  });
}

async function recoverProviderObject(ctx, row, kind, authorizedAt) {
  const elapsedBoundary = Math.floor(Date.parse(authorizedAt) / 1000) - clockToleranceSeconds;
  const latestTime = Math.floor(ctx.now() / 1000) + clockToleranceSeconds;
  if (elapsedBoundary < 1 || elapsedBoundary > latestTime) throw new Error("Invalid payout authorization timestamp");
  const query = new URLSearchParams({ limit: String(listLimit), "created[gte]": String(elapsedBoundary) });
  const isTransfer = kind === "transfers";
  if (isTransfer) {
    query.set("destination", row.connected_account_id);
    query.set("transfer_group", transferGroup(row));
  }
  const result = await stripeRequest(ctx, `/${kind}?${query}`, isTransfer ? {} : { account: row.connected_account_id });
  if (result?.object !== "list" || result.has_more !== false || !Array.isArray(result.data)
      || result.data.length > listLimit) throw new Error("Incomplete Stripe payout recovery list");
  const found = result.data.filter((object) => object?.metadata?.cosign_withdrawal_id === row.withdrawal_id
    || (isTransfer && object?.transfer_group === transferGroup(row)));
  if (found.length > 1) throw new Error("Ambiguous Stripe payout recovery list");
  if (found.length === 0) return null;
  const object = found[0];
  if (!Number.isSafeInteger(object.created) || object.created < elapsedBoundary || object.created > latestTime) {
    throw new Error("Unexpected Stripe payout recovery timestamp");
  }
  return isTransfer ? verifyTransfer(object, row, null) : verifyPayout(object, row);
}

async function transferFunds(ctx, row) {
  if (row.stripe_transfer_id) {
    return verifyTransfer(await stripeRequest(ctx, `/transfers/${row.stripe_transfer_id}`), row, row.stripe_transfer_id);
  }
  if (row.transfer_authorized_at) {
    const recovered = await recoverProviderObject(ctx, row, "transfers", row.transfer_authorized_at);
    if (recovered) {
      await record(ctx, row, "transfer", recovered.id);
      return recovered;
    }
  }
  if (!await refreshConnectStatus(ctx, row)
      || !await ensureManualSchedule(ctx, row, row.transfer_authorized_at === null)
      || !await authorize(ctx, row, "transfer")) return null;

  const transfer = verifyTransfer(await stripeRequest(ctx, "/transfers", {
    params: providerParams(row, { destination: row.connected_account_id, transfer_group: transferGroup(row) }),
    idempotencyKey: `cosign_live_transfer_${row.withdrawal_id}`,
  }), row, null);
  await record(ctx, row, "transfer", transfer.id);
  return transfer;
}

async function transferIsAvailable(ctx, row, transfer) {
  const paymentID = expandableID(transfer.destination_payment);
  if (paymentID == null) return false;
  if (!matches(paymentID, paymentPattern)) throw new Error("Invalid Stripe destination payment");
  const account = row.connected_account_id;
  const currency = row.currency_code.toLowerCase();
  const query = new URLSearchParams({ source: paymentID, limit: "2" });
  const history = await stripeRequest(ctx, `/balance_transactions?${query}`, { account });
  if (history?.object !== "list" || history.has_more !== false || !Array.isArray(history.data)
      || history.data.length > 1) {
    throw new Error("Ambiguous Stripe destination payment balance");
  }
  if (history.data.length === 0) return false;
  const transaction = history.data[0];
  if (transaction?.object !== "balance_transaction" || !matches(transaction.id, balanceTransactionPattern)
      || expandableID(transaction.source) !== paymentID || transaction.type !== "payment"
      || (transaction.balance_type !== undefined && transaction.balance_type !== "payments")
      || !hasExactAmount(transaction, row) || transaction.exchange_rate != null
      || transaction.fee !== 0 || transaction.net !== row.payout_amount_minor
      || !Number.isSafeInteger(transaction.available_on) || transaction.available_on <= 0
      || !["available", "pending"].includes(transaction.status)) throw new Error("Unexpected Stripe transfer balance proof");
  if (transaction.status !== "available" || transaction.available_on > Math.floor(ctx.now() / 1000)) return false;

  const balance = await stripeRequest(ctx, "/balance", { account });
  if (balance?.object !== "balance" || balance.livemode !== true || !Array.isArray(balance.available)) {
    throw new Error("Unexpected Stripe connected balance");
  }
  const currencies = balance.available.filter((entry) => entry?.currency === currency);
  if (currencies.length > 1) throw new Error("Ambiguous Stripe connected balance");
  if (currencies.length === 0) return false;
  const entry = currencies[0];
  const availableSource = entry.source_types?.[sourceType];
  if (!Number.isSafeInteger(entry.amount) || (availableSource != null && !Number.isSafeInteger(availableSource))) {
    throw new Error("Unexpected Stripe connected currency balance");
  }
  return entry.amount >= row.payout_amount_minor && (availableSource ?? 0) >= row.payout_amount_minor;
}

async function processClaim(ctx, row) {
  if (row.payout_authorized_at) {
    const recovered = await recoverProviderObject(ctx, row, "payouts", row.payout_authorized_at);
    if (recovered) {
      await record(ctx, row, "payout", recovered.id);
      return "awaiting_webhook";
    }
  }
  const transfer = await transferFunds(ctx, row);
  if (!transfer) return "deferred";
  if (row.stripe_transfer_id || row.transfer_authorized_at) {
    if (!await refreshConnectStatus(ctx, row)) return "deferred";
  }
  if (!await ensureManualSchedule(ctx, row, false) || !await transferIsAvailable(ctx, row, transfer)
      || !await authorize(ctx, row, "payout")) return "deferred";

  const payout = verifyPayout(await stripeRequest(ctx, "/payouts", {
    account: row.connected_account_id,
    params: providerParams(row, { method: "standard", description: "Cosign creator withdrawal" }),
    idempotencyKey: `cosign_live_payout_${row.withdrawal_id}`,
  }), row);
  await record(ctx, row, "payout", payout.id);
  return "awaiting_webhook";
}

export function createStripeLiveCreatorPayoutWorkerHandler({ env, fetcher = fetch, now = () => Date.now() }) {
  return async function handleStripeLiveCreatorPayoutWorker(request) {
    if (request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    if (request.headers.has("origin")) return jsonResponse(403, { error: "forbidden" });
    const config = workerConfiguration(env);
    if (!config) return jsonResponse(404, { error: "not_found" });
    if (!await authorizedBearer(request, config.workerSecret)) return jsonResponse(401, { error: "unauthorized" });
    const { payload } = await readBoundedPayload(request);
    if (typeof payload !== "string" || !["", "{}"].includes(payload.trim())) {
      return jsonResponse(400, { error: "invalid_worker_request" });
    }

    try {
      const ctx = { config, fetcher, now };
      const row = await callPayoutRPC(ctx, "claim_creator_wallet_live_payout_work", {});
      if (row === null) return jsonResponse(200, { ok: true, result: "idle" });
      if (!validClaim(row)) throw new Error("Invalid payout claim");
      return jsonResponse(200, { ok: true, result: await processClaim(ctx, row) });
    } catch {
      return jsonResponse(503, { error: "live_payout_work_unavailable" });
    }
  };
}
