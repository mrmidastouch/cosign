import {
  configuredServiceKey, envValue, jsonResponse, readBoundedPayload, serviceHeaders,
} from "./stripe-webhook-transport.mjs";

const productionHost = "hecmarjdbxnconcipnxp.supabase.co";
const functionPath = "/stripe-live-connect-onboarding";
const gatewayPath = "/functions/v1" + functionPath;
const stripeURL = "https://api.stripe.com/v1";
const stripeConnectHost = "connect.stripe.com";
const environmentMarker = "production_live";
const createKeyPrefix = "cosign_live_connect_";
const uuidPattern = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const accountPattern = /^acct_[A-Za-z0-9]+$/;
const statusStates = ["not_started", "setup_started", "action_required", "under_review", "verified"];
const maxRequestBytes = 4 * 1024;
const maxCreationAge = 20 * 60 * 60 * 1000;
const clockSkewTolerance = 10_000;

function matches(value, pattern) {
  return typeof value === "string" && pattern.test(value);
}

function reservationID(key) {
  if (typeof key !== "string" || !key.startsWith(createKeyPrefix)) return null;
  const suffix = key.slice(createKeyPrefix.length);
  return matches(suffix, uuidPattern) ? suffix : null;
}

function publishableKey(env) {
  const raw = envValue(env, "SUPABASE_PUBLISHABLE_KEYS");
  if (raw) {
    try {
      const key = JSON.parse(raw)?.default;
      if (typeof key === "string" && key.trim()) return key.trim();
    } catch {
      if (raw.startsWith("sb_publishable_")) return raw;
    }
  }
  return envValue(env, "SUPABASE_ANON_KEY");
}

function runtimeConfig(env) {
  if (envValue(env, "COSIGN_BACKEND_ENV") !== "production"
      || envValue(env, "COSIGN_STRIPE_LIVE_CONNECT_ENABLED") !== "true"
      || envValue(env, "COSIGN_STRIPE_LIVE_CONNECT_MODE") !== "live") return null;

  let url;
  try {
    url = new URL(envValue(env, "SUPABASE_URL"));
  } catch {
    return null;
  }
  if (url.protocol !== "https:" || url.hostname !== productionHost || url.username
      || url.password || url.port || url.pathname !== "/" || url.search || url.hash) return null;

  const config = {
    supabaseURL: url.origin,
    serviceKey: configuredServiceKey(env),
    publishableKey: publishableKey(env),
    stripeKey: envValue(env, "STRIPE_LIVE_CONNECT_ONBOARDING_SECRET_KEY"),
  };
  return config.serviceKey && config.publishableKey && /^rk_live_[A-Za-z0-9]+$/.test(config.stripeKey)
    ? config : null;
}

function userHeaders(config, bearer) {
  return {
    apikey: config.publishableKey,
    Authorization: `Bearer ${bearer}`,
    "Content-Type": "application/json",
    "Content-Profile": "public",
    "Accept-Profile": "public",
  };
}

async function verifiedUser(ctx, bearer) {
  const response = await ctx.fetcher(ctx.config.supabaseURL + "/auth/v1/user", {
    method: "GET",
    headers: userHeaders(ctx.config, bearer),
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
  });
  if (response.status === 401 || response.status === 403) return null;
  if (!response.ok) throw new Error("Auth unavailable");
  const user = await response.json();
  return matches(user?.id, uuidPattern) ? user.id : null;
}

async function callRPC(ctx, name, body, bearer) {
  const response = await ctx.fetcher(`${ctx.config.supabaseURL}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: bearer ? userHeaders(ctx.config, bearer) : serviceHeaders(ctx.config),
    body: JSON.stringify(body),
    redirect: "error",
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) throw new Error("Onboarding RPC unavailable");
  return await response.json();
}

function singleRow(rows, optional = false) {
  if (!Array.isArray(rows) || rows.length > 1 || (!optional && rows.length !== 1)) {
    throw new Error("Unexpected onboarding RPC result");
  }
  if (rows.length === 1 && (!rows[0] || typeof rows[0] !== "object" || Array.isArray(rows[0]))) {
    throw new Error("Unexpected onboarding RPC row");
  }
  return rows[0];
}

async function stripeRequest(ctx, path, params, idempotencyKey) {
  const headers = { Authorization: `Bearer ${ctx.config.stripeKey}` };
  if (params) headers["Content-Type"] = "application/x-www-form-urlencoded";
  if (idempotencyKey) headers["Idempotency-Key"] = idempotencyKey;
  const response = await ctx.fetcher(stripeURL + path, {
    method: params ? "POST" : "GET",
    headers,
    body: params?.toString(),
    redirect: "error",
    signal: AbortSignal.timeout(15_000),
  });
  if (!response.ok) throw new Error("Stripe Connect unavailable");
  const { payload } = await readBoundedPayload(response);
  if (typeof payload !== "string") throw new Error("Invalid Stripe response");
  return JSON.parse(payload);
}

export function verifiedAccount(account, key, expectedID) {
  const controller = account?.controller;
  const reservation = reservationID(key);
  if (account?.object !== "account" || !matches(account.id, accountPattern)
      || (expectedID !== undefined && account.id !== expectedID)
      || (Object.hasOwn(account, "livemode") && account.livemode !== true)
      || account.metadata?.cosign_environment !== environmentMarker
      || !reservation || account.metadata?.cosign_connect_reservation !== reservation
      || controller?.fees?.payer !== "application" || controller.losses?.payments !== "application"
      || controller.stripe_dashboard?.type !== "express" || controller.requirement_collection !== "stripe"
      || (Object.hasOwn(controller, "is_controller") && controller.is_controller !== true)) {
    throw new Error("Unexpected Stripe Connect account");
  }
  return account;
}

function accountMaterial(row) {
  if (!matches(row?.stripe_account_id, accountPattern) || !reservationID(row.idempotency_key)) {
    throw new Error("Invalid Connect account material");
  }
  return { accountID: row.stripe_account_id, key: row.idempotency_key };
}

async function reserveAccount(ctx, userID) {
  const setup = singleRow(await callRPC(ctx, "begin_creator_stripe_live_connect_setup", {
    p_creator_user_id: userID,
  }));
  const reservation = reservationID(setup.idempotency_key);
  const startedAt = Date.parse(setup.creation_started_at);
  if (!reservation || typeof setup.should_create !== "boolean"
      || typeof setup.creation_started_at !== "string" || !Number.isFinite(startedAt)) {
    throw new Error("Invalid Connect reservation");
  }
  if (!setup.should_create) return accountMaterial(setup);
  const age = ctx.now() - startedAt;
  if (setup.stripe_account_id !== null || !Number.isFinite(age)
      || age < -clockSkewTolerance || age >= maxCreationAge) {
    throw new Error("Expired or invalid Connect creation reservation");
  }

  // The Express controller lets Stripe collect requirements through hosted onboarding.
  const params = new URLSearchParams({
    "controller[fees][payer]": "application",
    "controller[losses][payments]": "application",
    "controller[stripe_dashboard][type]": "express",
    "metadata[cosign_environment]": environmentMarker,
    "metadata[cosign_connect_reservation]": reservation,
  });
  const account = verifiedAccount(
    await stripeRequest(ctx, "/accounts", params, setup.idempotency_key), setup.idempotency_key,
  );
  const bound = await callRPC(ctx, "bind_creator_stripe_live_connect_account", {
    p_creator_user_id: userID,
    p_stripe_account_id: account.id,
    p_idempotency_key: setup.idempotency_key,
  });
  if (bound !== true) throw new Error("Connect account binding failed");
  return { accountID: account.id, key: setup.idempotency_key };
}

function requirementFields(value) {
  if (!Array.isArray(value) || value.some((item) => typeof item !== "string" || !item)) {
    throw new Error("Invalid Stripe account requirements");
  }
  return value;
}

export function stripeLiveConnectStatusFacts(account) {
  const requirements = account.requirements;
  const due = new Set([
    ...requirementFields(requirements?.currently_due),
    ...requirementFields(requirements?.past_due),
  ]);
  const pending = requirementFields(requirements?.pending_verification);
  const disabledReason = requirements?.disabled_reason;
  const transfers = account.capabilities?.transfers;
  if (typeof account.details_submitted !== "boolean" || typeof account.payouts_enabled !== "boolean"
      || (disabledReason !== null && typeof disabledReason !== "string")
      || (transfers != null && !["active", "inactive", "pending", "unrequested"].includes(transfers))
      || due.size > 500) throw new Error("Invalid Stripe account status");

  const reviewPending = pending.length > 0
    || ["requirements.pending_verification", "under_review"].includes(disabledReason);
  const restricted = disabledReason !== null;
  return {
    p_details_submitted: account.details_submitted,
    p_payouts_enabled: account.payouts_enabled,
    p_transfers_active: transfers === "active",
    p_currently_due_count: due.size,
    p_review_pending: reviewPending,
    p_restricted: restricted,
  };
}

async function syncAccount(ctx, userID, { accountID, key }) {
  const checkedAt = new Date(ctx.now()).toISOString();
  const path = `/accounts/${accountID}`;
  let account = verifiedAccount(await stripeRequest(ctx, path), key, accountID);
  const requestedTransfers = account.capabilities?.transfers;
  if (account.details_submitted === true && matches(account.country, /^[A-Z]{2}$/)
      && (requestedTransfers == null || requestedTransfers === "unrequested")) {
    const params = new URLSearchParams({ "capabilities[transfers][requested]": "true" });
    account = verifiedAccount(
      await stripeRequest(ctx, path, params, `cosign_live_transfers_${reservationID(key)}`), key, accountID,
    );
  }
  const changed = await callRPC(ctx, "update_creator_stripe_live_connect_status", {
    p_creator_user_id: userID,
    p_stripe_account_id: accountID,
    ...stripeLiveConnectStatusFacts(account),
    p_checked_at: checkedAt,
  });
  if (changed !== true) throw new Error("Connect account status update failed");
}

function validatedHandoff(row, now, purpose) {
  if (!matches(row?.handoff_id, uuidPattern)
      || typeof row.expires_at !== "string" || !Number.isFinite(Date.parse(row.expires_at))
      || Date.parse(row.expires_at) <= now) throw new Error("Invalid Connect handoff");

  if (purpose === "return") {
    if (row.return_token !== null || row.refresh_token !== null) throw new Error("Invalid consumed return");
  } else if (!matches(row.return_token, uuidPattern) || !matches(row.refresh_token, uuidPattern)
      || row.return_token === row.refresh_token || row.return_token === row.handoff_id
      || row.refresh_token === row.handoff_id) throw new Error("Invalid Connect handoff tokens");
  return row;
}

async function newAccountLink(ctx, accountID, handoff) {
  const callbacks = ctx.config.supabaseURL + gatewayPath;
  const params = new URLSearchParams({
    account: accountID,
    type: "account_onboarding",
    refresh_url: `${callbacks}/refresh?token=${handoff.refresh_token}`,
    return_url: `${callbacks}/return?token=${handoff.return_token}`,
    "collection_options[fields]": "eventually_due",
  });
  const link = await stripeRequest(ctx, "/account_links", params);
  if (link?.object !== "account_link" || typeof link.url !== "string"
      || !Number.isSafeInteger(link.expires_at)) throw new Error("Invalid Stripe Account Link");
  const url = new URL(link.url);
  const expiresAt = Math.min(link.expires_at * 1000, Date.parse(handoff.expires_at));
  if (url.protocol !== "https:" || url.hostname !== stripeConnectHost || url.port
      || url.username || url.password || url.hash || expiresAt <= ctx.now()) {
    throw new Error("Invalid Stripe Account Link");
  }
  return {
    ok: true, mode: "live", url: url.href,
    expires_at: new Date(expiresAt).toISOString(), handoff_id: handoff.handoff_id,
  };
}

async function start(ctx, userID) {
  const account = await reserveAccount(ctx, userID);
  await syncAccount(ctx, userID, account);
  const handoff = validatedHandoff(singleRow(await callRPC(ctx, "begin_creator_stripe_live_connect_handoff", {
    p_creator_user_id: userID, p_stripe_account_id: account.accountID,
  })), ctx.now(), "refresh");
  return await newAccountLink(ctx, account.accountID, handoff);
}

async function status(ctx, userID, bearer) {
  const material = singleRow(await callRPC(ctx, "get_creator_stripe_live_connect_material", {
    p_creator_user_id: userID,
  }), true);
  if (material) await syncAccount(ctx, userID, accountMaterial(material));
  const snapshot = await callRPC(ctx, "get_my_creator_stripe_live_connect_status", {}, bearer);
  const fields = ["details_submitted", "payouts_enabled", "transfers_active"];
  if (!statusStates.includes(snapshot?.state)
      || fields.some((field) => typeof snapshot[field] !== "boolean")
      || !Number.isSafeInteger(snapshot.currently_due_count)
      || snapshot.currently_due_count < 0 || snapshot.currently_due_count > 500
      || (snapshot.last_checked_at !== null && (typeof snapshot.last_checked_at !== "string"
        || !Number.isFinite(Date.parse(snapshot.last_checked_at))))) throw new Error("Invalid Connect status");

  return {
    state: snapshot.state,
    details_submitted: snapshot.details_submitted,
    payouts_enabled: snapshot.payouts_enabled,
    transfers_active: snapshot.transfers_active,
    currently_due_count: snapshot.currently_due_count,
    last_checked_at: snapshot.last_checked_at,
  };
}

function browserPage(statusCode, message, handoffID) {
  // All messages are selected by this handler. The only interpolated value from an RPC is a UUID.
  const wallet = matches(handoffID, uuidPattern)
    ? `<p><a href="com.join-cosign.ios://stripe-payout/setup-return?handoff_id=${handoffID}">Back to Wallet</a></p>`
    : "";
  return new Response(`<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Cosign payout setup</title><main><h1>${message}</h1><p>Return to Cosign to check your payout status.</p>${wallet}</main></html>`, {
    status: statusCode,
    headers: {
      "Cache-Control": "no-store",
      "Content-Type": "text/html; charset=utf-8",
      "Content-Security-Policy": "default-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
      "X-Frame-Options": "DENY",
    },
  });
}

async function browserCallback(ctx, url, purpose) {
  const tokens = url.searchParams.getAll("token");
  if ([...url.searchParams.keys()].length !== 1 || !matches(tokens[0], uuidPattern)) {
    return browserPage(400, "Setup link expired");
  }
  let handoff;
  try {
    const row = singleRow(await callRPC(ctx, "consume_creator_stripe_live_connect_handoff", {
      p_token: tokens[0], p_purpose: purpose,
    }), true);
    if (!row) return browserPage(400, "Setup link expired");
    const account = accountMaterial(row);
    if (!matches(row.creator_user_id, uuidPattern)) throw new Error("Invalid Connect callback owner");
    handoff = validatedHandoff(row, ctx.now(), purpose);
    if (purpose === "refresh" && [handoff.return_token, handoff.refresh_token].includes(tokens[0])) {
      throw new Error("Connect callback token was not rotated");
    }

    await syncAccount(ctx, row.creator_user_id, account);
    if (purpose === "return") return browserPage(200, "Payout status checked", handoff.handoff_id);
    const link = await newAccountLink(ctx, account.accountID, handoff);
    return new Response(null, { status: 303, headers: {
      Location: link.url,
      "Cache-Control": "no-store",
      "Referrer-Policy": "no-referrer",
      "X-Content-Type-Options": "nosniff",
    } });
  } catch {
    return browserPage(503, "Payout setup unavailable", handoff?.handoff_id);
  }
}

async function requestedAction(request) {
  const { payload } = await readBoundedPayload(request);
  if (typeof payload !== "string" || new TextEncoder().encode(payload).length > maxRequestBytes) return null;
  try {
    const body = JSON.parse(payload);
    return body && typeof body === "object" && Object.keys(body).length === 1
      && ["start", "status"].includes(body.action) ? body.action : null;
  } catch {
    return null;
  }
}

export function createStripeLiveConnectOnboardingHandler({ env, fetcher = fetch, now = () => Date.now() }) {
  return async function handleStripeLiveConnectOnboarding(request) {
    const url = new URL(request.url);
    const path = url.pathname.startsWith("/functions/v1/") ? url.pathname.slice("/functions/v1".length) : url.pathname;
    const purpose = path === functionPath + "/return" ? "return" : path === functionPath + "/refresh" ? "refresh" : null;
    if (path !== functionPath && purpose === null) return jsonResponse(404, { error: "not_found" });

    if (purpose && request.method !== "GET") return browserPage(405, "Request unavailable");
    if (!purpose && request.method !== "POST") return jsonResponse(405, { error: "method_not_allowed" });
    const config = runtimeConfig(env);
    if (!config) return purpose ? browserPage(404, "Payout setup unavailable")
      : jsonResponse(404, { error: "payout_setup_unavailable" });

    const ctx = { config, fetcher, now };
    if (purpose) return await browserCallback(ctx, url, purpose);

    const authorization = request.headers.get("authorization") ?? "";
    const bearer = authorization.length <= 8192 ? /^Bearer\s+(\S+)$/i.exec(authorization)?.[1] : null;
    if (!bearer) return jsonResponse(401, { error: "auth_required" });
    try {
      const userID = await verifiedUser(ctx, bearer);
      if (!userID) return jsonResponse(401, { error: "auth_required" });
      const action = await requestedAction(request);
      if (action === "status") return jsonResponse(200, { ok: true, mode: "live", status: await status(ctx, userID, bearer) });
      if (action === "start") return jsonResponse(200, await start(ctx, userID));
      return jsonResponse(400, { error: "invalid_request" });
    } catch {
      return jsonResponse(503, { error: "payout_setup_unavailable" });
    }
  };
}
