import assert from "node:assert/strict";
import test from "node:test";
import { createStripeLiveConnectOnboardingHandler } from "../../_shared/stripe-live-connect-onboarding.mjs";

const backend = "https://hecmarjdbxnconcipnxp.supabase.co";
const gateway = backend + "/functions/v1/stripe-live-connect-onboarding";
const runtime = backend + "/stripe-live-connect-onboarding";
const stripe = "https://api.stripe.com";
const env = {
  SUPABASE_URL: backend,
  SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_TestBackendOnly" }),
  SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "sb_publishable_UnitFixture" }),
  COSIGN_BACKEND_ENV: "production",
  COSIGN_STRIPE_LIVE_CONNECT_ENABLED: "true",
  COSIGN_STRIPE_LIVE_CONNECT_MODE: "live",
  STRIPE_LIVE_CONNECT_ONBOARDING_SECRET_KEY: "rk_live_MockedRestrictedKeyOnly",
};
const userID = "10000000-0000-4000-8000-000000000001";
const accountID = "acct_MockedLiveAccount";
const reservation = "10000000-0000-4000-8000-000000000002";
const key = "cosign_live_connect_" + reservation;
const handoffID = "10000000-0000-4000-8000-000000000003";
const refreshToken = "10000000-0000-4000-8000-000000000004";
const returnToken = "10000000-0000-4000-8000-000000000005";
const rotatedRefresh = "10000000-0000-4000-8000-000000000006";
const rotatedReturn = "10000000-0000-4000-8000-000000000007";
const bearer = "private-user-session";
const time = Date.parse("2026-12-03T18:00:00Z");
const expiry = new Date(time + 600_000).toISOString();
const handoff = { handoff_id: handoffID, refresh_token: refreshToken, return_token: returnToken, expires_at: expiry };
const material = { stripe_account_id: accountID, idempotency_key: key };
const newReservation = {
  stripe_account_id: null, idempotency_key: key, should_create: true,
  creation_started_at: new Date(time - 1000).toISOString(),
};
const controller = {
  fees: { payer: "application" }, losses: { payments: "application" },
  stripe_dashboard: { type: "express" }, requirement_collection: "stripe", is_controller: true,
};
const requirements = { currently_due: [], past_due: [], pending_verification: [], disabled_reason: null };
const account = {
  object: "account", id: accountID, controller, country: "US", email: "private@example.invalid",
  metadata: { cosign_environment: "production_live", cosign_connect_reservation: reservation },
  details_submitted: false, payouts_enabled: false, capabilities: {}, requirements,
};
const coarseStatus = {
  state: "setup_started", details_submitted: false, payouts_enabled: false, transfers_active: false,
  currently_due_count: 0, last_checked_at: new Date(time).toISOString(),
};
const hostedURL = `https://connect.stripe.com/setup/c/${accountID}/temporary`;
const stripeLink = { object: "account_link", url: hostedURL, expires_at: time / 1000 + 3600 };

function fixture({
  environment = {}, reservationResponse = [newReservation], materialResponse = [material],
  statusResponse = coarseStatus, createResponse = account, retrieveResponse = account,
  updateResponse = account, linkResponse = stripeLink, handoffResponse = [handoff],
  bindResponse = true, saveResponse = true, authStatus = 200, consumeResponse, providerDelay = 0,
} = {}) {
  const calls = [];
  const used = new Set();
  let currentTime = time;
  const worker = createStripeLiveConnectOnboardingHandler({
    env: { ...env, ...environment },
    now: () => currentTime,
    fetcher: async (url, options) => {
      calls.push({ url, ...options });
      if (url === backend + "/auth/v1/user") return Response.json({ id: userID, email: account.email }, { status: authStatus });
      const rpcPrefix = backend + "/rest/v1/rpc/";
      if (url.startsWith(rpcPrefix)) {
        const method = url.slice(rpcPrefix.length);
        const body = JSON.parse(options.body);
        switch (method) {
          case "begin_creator_stripe_live_connect_setup": return Response.json(reservationResponse);
          case "bind_creator_stripe_live_connect_account": return Response.json(bindResponse);
          case "get_creator_stripe_live_connect_material": return Response.json(materialResponse);
          case "get_my_creator_stripe_live_connect_status": return Response.json(statusResponse);
          case "update_creator_stripe_live_connect_status": return Response.json(saveResponse);
          case "begin_creator_stripe_live_connect_handoff": return Response.json(handoffResponse);
          case "consume_creator_stripe_live_connect_handoff": {
            if (consumeResponse !== undefined) return Response.json(consumeResponse);
            if (used.has(body.p_token)) return Response.json([]);
            if (body.p_purpose === "refresh" && body.p_token === refreshToken) {
              used.add(refreshToken);
              used.add(returnToken);
              return Response.json([{ ...material, ...handoff, creator_user_id: userID,
                refresh_token: rotatedRefresh, return_token: rotatedReturn }]);
            }
            if (body.p_purpose === "return" && [returnToken, rotatedReturn].includes(body.p_token)) {
              used.add(body.p_token);
              return Response.json([{ ...material, ...handoff, creator_user_id: userID,
                refresh_token: null, return_token: null }]);
            }
            return Response.json([]);
          }
          default: throw new Error("Unexpected RPC");
        }
      }
      if (url === stripe + "/v1/accounts") return Response.json(createResponse);
      if (url === `${stripe}/v1/accounts/${accountID}`) {
        currentTime += providerDelay;
        return Response.json(options.method === "POST" ? updateResponse : retrieveResponse);
      }
      if (url === stripe + "/v1/account_links") return Response.json(linkResponse);
      throw new Error("Unexpected endpoint");
    },
  });

  function post(body = { action: "start" }, token = bearer, url = gateway) {
    return worker(new Request(url, {
      method: "POST", headers: token ? { Authorization: `Bearer ${token}` } : {},
      body: JSON.stringify(body),
    }));
  }
  function callback(purpose, token, base = gateway) {
    return worker(new Request(`${base}/${purpose}?token=${token}`));
  }
  return { calls, post, callback };
}

const expectedStripeCreate = {
  "controller[fees][payer]": "application",
  "controller[losses][payments]": "application",
  "controller[stripe_dashboard][type]": "express",
  "metadata[cosign_environment]": "production_live",
  "metadata[cosign_connect_reservation]": reservation,
};

test("gates Live Connect on the exact Production target and restricted onboarding key", async () => {
  for (const environment of [
    { COSIGN_STRIPE_LIVE_CONNECT_ENABLED: undefined },
    { COSIGN_STRIPE_LIVE_CONNECT_MODE: "test" },
    { COSIGN_BACKEND_ENV: "staging" },
    { SUPABASE_URL: "https://uezrfdruqotvwzlzglqi.supabase.co" },
    { SUPABASE_URL: backend + ".example.invalid" },
    { SUPABASE_URL: backend + ":8443" },
    { SUPABASE_URL: backend + "/other" },
    { STRIPE_LIVE_CONNECT_ONBOARDING_SECRET_KEY: "sk_live_BroadKey" },
    { STRIPE_LIVE_CONNECT_ONBOARDING_SECRET_KEY: "rk_test_WrongMode" },
    { STRIPE_LIVE_CONNECT_ONBOARDING_SECRET_KEY: undefined, STRIPE_LIVE_SECRET_KEY: "rk_live_OtherKey" },
    { SUPABASE_PUBLISHABLE_KEYS: undefined },
    { SUPABASE_SECRET_KEYS: undefined },
  ]) {
    const { post, callback, calls } = fixture({ environment });
    assert.equal((await post()).status, 404);
    assert.equal((await callback("return", returnToken)).status, 404);
    assert.equal(calls.length, 0);
  }
});

test("requires verified bearer and rejects identity, funding, or URL input", async () => {
  const missingAuth = fixture();
  assert.equal((await missingAuth.post({ action: "start" }, null)).status, 401);
  assert.equal(missingAuth.calls.length, 0);
  const rejectedAuth = fixture({ authStatus: 401 });
  assert.equal((await rejectedAuth.post()).status, 401);
  assert.equal(rejectedAuth.calls.length, 1);
  const invalidBody = fixture();
  for (const body of [
    { action: "start", creator_user_id: userID }, { action: "start", amount: 100 },
    { action: "start", refresh_url: "https://example.invalid" }, { action: "pay" }, { unknown: "start" },
  ]) assert.equal((await invalidBody.post(body)).status, 400);
  assert.equal(invalidBody.calls.length, 5);
  assert.ok(invalidBody.calls.every(({ url }) => url === backend + "/auth/v1/user"));
});

test("starts a Live Express account without user identity metadata and creates a capped Stripe-hosted link", async () => {
  const { post, calls } = fixture();
  const response = await post();
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true, mode: "live", url: hostedURL, expires_at: expiry, handoff_id: handoffID });
  assert.deepEqual(calls.map(({ url }) => url), [
    backend + "/auth/v1/user",
    backend + "/rest/v1/rpc/begin_creator_stripe_live_connect_setup",
    stripe + "/v1/accounts",
    backend + "/rest/v1/rpc/bind_creator_stripe_live_connect_account",
    stripe + `/v1/accounts/${accountID}`,
    backend + "/rest/v1/rpc/update_creator_stripe_live_connect_status",
    backend + "/rest/v1/rpc/begin_creator_stripe_live_connect_handoff",
    stripe + "/v1/account_links",
  ]);
  assert.equal(calls[0].headers.Authorization, `Bearer ${bearer}`);
  assert.equal(calls[1].headers.apikey, "sb_secret_TestBackendOnly");
  assert.equal(calls[2].headers.Authorization, "Bearer rk_live_MockedRestrictedKeyOnly");
  assert.equal(calls[2].headers["Idempotency-Key"], key);
  assert.deepEqual(Object.fromEntries(new URLSearchParams(calls[2].body)), expectedStripeCreate);
  assert.deepEqual(JSON.parse(calls[3].body), {
    p_creator_user_id: userID, p_stripe_account_id: accountID, p_idempotency_key: key,
  });
  assert.deepEqual(Object.fromEntries(new URLSearchParams(calls[7].body)), {
    account: accountID, type: "account_onboarding", "collection_options[fields]": "eventually_due",
    refresh_url: `${gateway}/refresh?token=${refreshToken}`, return_url: `${gateway}/return?token=${returnToken}`,
  });
  assert.ok(calls.every(({ redirect }) => redirect === "error"));
});

test("reuses a bound account and refuses stale or inconsistent creation reservations", async () => {
  const bound = { ...newReservation, ...material, should_create: false };
  const reused = fixture({ reservationResponse: [bound] });
  assert.equal((await reused.post()).status, 200);
  assert.ok(!reused.calls.some(({ url }) => url === stripe + "/v1/accounts"));
  for (const row of [
    { ...newReservation, creation_started_at: new Date(time - 20 * 3600_000).toISOString() },
    { ...newReservation, creation_started_at: new Date(time + 10_001).toISOString() },
    { ...newReservation, stripe_account_id: accountID }, { ...newReservation, idempotency_key: "cosign_test_connect_" + reservation },
  ]) {
    const invalid = fixture({ reservationResponse: [row] });
    assert.equal((await invalid.post()).status, 503);
    assert.equal(invalid.calls.length, 2);
  }
});

test("retries creation with the same reservation key if account binding does not confirm", async () => {
  const { post, calls } = fixture({ bindResponse: false });
  assert.equal((await post()).status, 503);
  assert.equal((await post()).status, 503);
  const creates = calls.filter(({ url }) => url === stripe + "/v1/accounts");
  assert.deepEqual(creates.map((call) => call.headers["Idempotency-Key"]), [key, key]);
  assert.equal(creates[0].body, creates[1].body);
  assert.ok(!calls.some(({ url }) => url === stripe + "/v1/account_links"));
});

test("checks Live marker, exact reservation, account ID and Express controller on every provider response", async () => {
  for (const modification of [
    { livemode: false }, { livemode: null }, { id: "acct_bad/path" },
    { metadata: { ...account.metadata, cosign_environment: "staging_test" } },
    { metadata: { ...account.metadata, cosign_connect_reservation: userID } },
    { controller: { ...controller, requirement_collection: "application" } },
    { controller: { ...controller, fees: { payer: "account" } } },
    { controller: { ...controller, losses: { payments: "stripe" } } },
    { controller: { ...controller, stripe_dashboard: { type: "full" } } },
  ]) {
    const invalid = fixture({ createResponse: { ...account, ...modification } });
    assert.equal((await invalid.post()).status, 503);
    assert.ok(!invalid.calls.some(({ url }) => url.includes("/bind_creator") || url.endsWith("/account_links")));
  }
  const wrongAccount = fixture({ retrieveResponse: { ...account, id: "acct_Other" } });
  assert.equal((await wrongAccount.post({ action: "status" })).status, 503);
  assert.ok(!wrongAccount.calls.some(({ url }) => url.includes("/update_creator")));
  const unsafeUpdate = fixture({ retrieveResponse: { ...account, details_submitted: true },
    updateResponse: { ...account, livemode: false } });
  assert.equal((await unsafeUpdate.post({ action: "status" })).status, 503);
  assert.ok(!unsafeUpdate.calls.some(({ url }) => url.includes("/update_creator")));
});

test("requests transfers only after submitted details and country, then returns a sanitized SQL status", async () => {
  const submitted = { ...account, details_submitted: true, capabilities: { transfers: "unrequested" } };
  const updated = {
    ...submitted, livemode: true, capabilities: { transfers: "active" },
    requirements: { ...requirements, currently_due: ["company.name", "external_account"],
      past_due: ["external_account", "representative.last_name"], pending_verification: ["company.tax_id"],
      disabled_reason: "requirements.past_due" },
  };
  const snapshot = {
    ...coarseStatus, state: "action_required", details_submitted: true, transfers_active: true,
    currently_due_count: 3,
  };
  const { post, calls } = fixture({
    retrieveResponse: submitted, updateResponse: updated, providerDelay: 1000,
    statusResponse: { ...snapshot, stripe_account_id: accountID, private_email: account.email },
  });
  const response = await post({ action: "status" });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true, mode: "live", status: snapshot });
  const accountUpdate = calls.find(({ method, url }) => method === "POST" && url === `${stripe}/v1/accounts/${accountID}`);
  assert.deepEqual(Object.fromEntries(new URLSearchParams(accountUpdate.body)), {
    "capabilities[transfers][requested]": "true",
  });
  assert.equal(accountUpdate.headers["Idempotency-Key"], "cosign_live_transfers_" + reservation);
  const updateFacts = calls.find(({ url }) => url.endsWith("/update_creator_stripe_live_connect_status"));
  assert.deepEqual(JSON.parse(updateFacts.body), {
    p_creator_user_id: userID, p_stripe_account_id: accountID, p_details_submitted: true,
    p_payouts_enabled: false, p_transfers_active: true, p_currently_due_count: 3,
    p_review_pending: true, p_restricted: true, p_checked_at: new Date(time).toISOString(),
  });
  assert.equal(calls.at(-1).url, backend + "/rest/v1/rpc/get_my_creator_stripe_live_connect_status");
  assert.equal(calls.at(-1).headers.Authorization, `Bearer ${bearer}`);
  assert.equal(calls.at(-1).headers.apikey, "sb_publishable_UnitFixture");
});

test("handles never-started status and does not request capabilities for an unconfirmed country or existing transfers", async () => {
  const fresh = fixture({
    materialResponse: [], statusResponse: { ...coarseStatus, state: "not_started", last_checked_at: null },
  });
  assert.equal((await fresh.post({ action: "status" })).status, 200);
  assert.ok(!fresh.calls.some(({ url }) => url.startsWith(stripe)));
  for (const retrieveResponse of [
    { ...account, country: null, details_submitted: true },
    { ...account, country: "us", details_submitted: true },
    { ...account, capabilities: { transfers: "pending" }, details_submitted: true },
  ]) {
    const current = fixture({ retrieveResponse });
    assert.equal((await current.post({ action: "status" })).status, 200);
    assert.ok(!current.calls.some(({ method, url }) => method === "POST" && url.startsWith(stripe)));
  }
});

test("marks restricted provider accounts and fails closed on missing status evidence", async () => {
  const restricted = fixture({ retrieveResponse: {
    ...account, requirements: { ...requirements, disabled_reason: "rejected.fraud" },
  } });
  assert.equal((await restricted.post({ action: "status" })).status, 200);
  const body = JSON.parse(restricted.calls.find(({ url }) => url.includes("/update_creator")).body);
  assert.equal(body.p_restricted, true);
  assert.equal(body.p_review_pending, false);
  for (const retrieveResponse of [
    { ...account, payouts_enabled: null }, { ...account, requirements: {} },
    { ...account, requirements: { ...requirements, past_due: ["external_account", 42] } },
    { ...account, capabilities: { transfers: "unexpected" } },
  ]) assert.equal((await fixture({ retrieveResponse }).post({ action: "status" })).status, 503);
  assert.equal((await fixture({ saveResponse: false }).post({ action: "status" })).status, 503);
  assert.equal((await fixture({ statusResponse: null }).post({ action: "status" })).status, 503);
});

test("never sends an unrestricted proof when Stripe reports a disabled reason even with empty due lists", async () => {
  for (const [disabledReason, reviewPending] of [
    ["requirements.past_due", false],
    ["requirements.pending_verification", true],
  ]) {
    const { post, calls } = fixture({ retrieveResponse: {
      ...account, details_submitted: true, payouts_enabled: true, capabilities: { transfers: "active" },
      requirements: { ...requirements, disabled_reason: disabledReason },
    } });
    assert.equal((await post({ action: "status" })).status, 200);
    const proof = JSON.parse(calls.find(({ url }) => url.includes("/update_creator")).body);
    assert.equal(proof.p_currently_due_count, 0);
    assert.equal(proof.p_restricted, true);
    assert.equal(proof.p_review_pending, reviewPending);
  }
});

test("refresh consumes a single token and rotates both callback tokens on the same handoff", async () => {
  const { calls, callback } = fixture();
  const response = await callback("refresh", refreshToken);
  assert.equal(response.status, 303);
  assert.equal(response.headers.get("Location"), hostedURL);
  assert.equal(response.headers.get("Referrer-Policy"), "no-referrer");
  assert.equal(await response.text(), "");
  assert.deepEqual(JSON.parse(calls[0].body), { p_token: refreshToken, p_purpose: "refresh" });
  const form = new URLSearchParams(calls.at(-1).body);
  assert.equal(form.get("return_url"), `${gateway}/return?token=${rotatedReturn}`);
  assert.equal(form.get("refresh_url"), `${gateway}/refresh?token=${rotatedRefresh}`);
  assert.equal((await callback("refresh", refreshToken)).status, 400);
  assert.equal((await callback("return", returnToken)).status, 400);

  const returned = await callback("return", rotatedReturn, runtime);
  assert.equal(returned.status, 200);
  const html = await returned.text();
  assert.ok(html.includes(`com.join-cosign.ios://stripe-payout/setup-return?handoff_id=${handoffID}`));
  for (const secret of [userID, accountID, returnToken, refreshToken, rotatedReturn, rotatedRefresh, account.email, key]) {
    assert.ok(!html.includes(secret));
  }
  assert.equal((await callback("return", rotatedReturn, runtime)).status, 400);
});

test("keeps browser callbacks on exact routes and rejects extraneous, mistyped, or wrong-purpose tokens", async () => {
  const wrongPath = fixture();
  assert.equal((await wrongPath.callback("return", returnToken, backend + "/other")).status, 404);
  assert.equal((await wrongPath.callback("return", returnToken, gateway + "/extra")).status, 404);
  assert.equal((await wrongPath.callback("return", `${returnToken}&token=${returnToken}`)).status, 400);
  assert.equal((await wrongPath.callback("return", `${returnToken}&owner=${userID}`)).status, 400);
  assert.equal((await wrongPath.callback("return", accountID)).status, 400);
  assert.equal(wrongPath.calls.length, 0);
  assert.equal((await wrongPath.callback("refresh", returnToken)).status, 400);
  assert.equal(wrongPath.calls.length, 1);
  const unrotated = fixture({ consumeResponse: [{ ...material, ...handoff, creator_user_id: userID }] });
  assert.equal((await unrotated.callback("refresh", refreshToken)).status, 503);
  assert.equal(unrotated.calls.length, 1);
});

test("rejects wrong or expired provider links and preserves a safe app return after refresh failures", async () => {
  for (const linkResponse of [
    { ...stripeLink, url: "http://connect.stripe.com/setup" },
    { ...stripeLink, url: "https://connect.stripe.com.example.invalid/setup" },
    { ...stripeLink, url: "https://connect.stripe.com:8443/setup" },
    { ...stripeLink, url: "https://account@connect.stripe.com/setup" },
    { ...stripeLink, expires_at: time / 1000 },
    { ...stripeLink, object: "login_link" },
  ]) {
    const { post, callback } = fixture({ linkResponse });
    assert.equal((await post()).status, 503);
    const refresh = await callback("refresh", refreshToken);
    assert.equal(refresh.status, 503);
    assert.equal(refresh.headers.get("Location"), null);
    assert.ok((await refresh.text()).includes(`handoff_id=${handoffID}`));
  }
});
