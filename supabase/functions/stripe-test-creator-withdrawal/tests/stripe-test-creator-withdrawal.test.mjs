import assert from "node:assert/strict";
import test from "node:test";

import {
  createStripeTestCreatorWithdrawalHandler,
  stripeTestWithdrawalTargetAllowed,
} from "../../_shared/stripe-test-creator-withdrawal.mjs";

const supabaseURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const ownerID = "f441b1a1-0ea1-42be-a1f1-34fb4f834dd4";
const requestID = "a7e4030d-79a9-4a27-a77d-2599ad703ad4";
const withdrawalID = "9d9f47a1-2a8a-4781-b3da-ff2355f5e709";
const connectedAccountID = "acct_testCreator123";
const transferID = "tr_testTransfer123";
const payoutID = "po_testPayout123";

function environment(overrides = {}) {
  return {
    COSIGN_STRIPE_TEST_WITHDRAWAL_ENABLED: "true",
    COSIGN_STRIPE_WITHDRAWAL_MODE: "test",
    COSIGN_BACKEND_ENV: "staging",
    SUPABASE_URL: supabaseURL,
    SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "sb_publishable_test" }),
    SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_test" }),
    STRIPE_TEST_WITHDRAWAL_SECRET_KEY: "rk_test_restricted_key_for_tests_1234",
    ...overrides,
  };
}

function claim(overrides = {}) {
  return {
    owner_user_id: ownerID,
    request_id: requestID,
    withdrawal_id: withdrawalID,
    stripe_account_id: connectedAccountID,
    status: "requested",
    payout_state: "processing",
    payout_attempt: 1,
    amount_minor: 1500,
    payout_amount_minor: 1446,
    currency_code: "USD",
    stripe_transfer_id: null,
    stripe_payout_id: null,
    ...overrides,
  };
}

function request(body = { request_id: requestID }) {
  return new Request(`${supabaseURL}/functions/v1/stripe-test-creator-withdrawal`, {
    method: "POST",
    headers: {
      authorization: "Bearer synthetic-staging-user-token",
      "content-type": "application/json",
    },
    body: JSON.stringify(body),
  });
}

function routeOf(url) {
  return new URL(String(url)).pathname;
}

test("allows only the explicit Staging project and Test payout gates", () => {
  assert.equal(stripeTestWithdrawalTargetAllowed({
    enabled: "true", mode: "test", backendEnvironment: "staging", supabaseURL,
  }), true);
  assert.equal(stripeTestWithdrawalTargetAllowed({
    enabled: "false", mode: "test", backendEnvironment: "staging", supabaseURL,
  }), false);
  assert.equal(stripeTestWithdrawalTargetAllowed({
    enabled: "true", mode: "live", backendEnvironment: "staging", supabaseURL,
  }), false);
  assert.equal(stripeTestWithdrawalTargetAllowed({
    enabled: "true", mode: "test", backendEnvironment: "production", supabaseURL,
  }), false);
  assert.equal(stripeTestWithdrawalTargetAllowed({
    enabled: "true", mode: "test", backendEnvironment: "staging",
    supabaseURL: "https://attacker.example",
  }), false);
  assert.equal(stripeTestWithdrawalTargetAllowed({
    enabled: "true", mode: "test", backendEnvironment: "staging",
    supabaseURL: `${supabaseURL}?next=https://attacker.example`,
  }), false);
});

test("fails closed before network calls while payout execution is disabled", async () => {
  let calls = 0;
  const handler = createStripeTestCreatorWithdrawalHandler({
    env: environment({ COSIGN_STRIPE_TEST_WITHDRAWAL_ENABLED: "false" }),
    fetcher: async () => { calls += 1; throw new Error("must not call"); },
  });
  const response = await handler(request());
  assert.equal(response.status, 404);
  assert.deepEqual(await response.json(), { error: "not_found" });
  assert.equal(calls, 0);
});

test("rejects malformed or caller-expanded requests before authenticating or reserving", async () => {
  let calls = 0;
  const handler = createStripeTestCreatorWithdrawalHandler({
    env: environment(),
    fetcher: async () => { calls += 1; throw new Error("must not call"); },
  });
  const response = await handler(request({ request_id: requestID, owner_user_id: ownerID }));
  assert.equal(response.status, 400);
  assert.deepEqual(await response.json(), { error: "invalid_request" });
  assert.equal(calls, 0);
});

test("moves only a validated Test-mode withdrawal through the reserved transfer and payout path", async () => {
  const calls = [];
  const handler = createStripeTestCreatorWithdrawalHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      calls.push({ address, options });
      const route = routeOf(address);
      if (route === "/auth/v1/user") return Response.json({ id: ownerID });
      if (route === "/rest/v1/rpc/begin_creator_wallet_withdrawal_payout") {
        assert.deepEqual(JSON.parse(options.body), {
          p_owner_user_id: ownerID,
          p_request_id: requestID,
          p_retry_failed: false,
        });
        return Response.json(claim());
      }
      if (address === "https://api.stripe.com/v1/balance_settings") {
        return Response.json({
          object: "balance_settings",
          payments: { payouts: { schedule: { interval: "manual" }, status: "enabled" } },
        });
      }
      if (address === "https://api.stripe.com/v1/transfers") {
        const params = new URLSearchParams(options.body);
        assert.equal(params.get("amount"), "1446");
        assert.equal(params.get("currency"), "usd");
        assert.equal(params.get("destination"), connectedAccountID);
        assert.equal(params.get("metadata[cosign_withdrawal_id]"), withdrawalID);
        return Response.json({
          object: "transfer",
          id: transferID,
          livemode: false,
          amount: 1446,
          currency: "usd",
          destination: connectedAccountID,
          metadata: {
            cosign_withdrawal_id: withdrawalID,
            cosign_payout_attempt: "1",
          },
        });
      }
      if (route === "/rest/v1/rpc/record_creator_wallet_withdrawal_transfer") {
        return Response.json(true);
      }
      if (address === "https://api.stripe.com/v1/balance") {
        assert.equal(options.method, "GET");
        assert.equal(options.headers["Stripe-Account"], connectedAccountID);
        return Response.json({
          object: "balance",
          livemode: false,
          available: [{ currency: "usd", amount: 1446 }],
        });
      }
      if (address === "https://api.stripe.com/v1/payouts") {
        assert.equal(options.headers["Stripe-Account"], connectedAccountID);
        assert.equal(options.headers["Idempotency-Key"],
          `cosign_creator_withdrawal_payout_${requestID}_1`);
        const params = new URLSearchParams(options.body);
        assert.equal(params.get("amount"), "1446");
        assert.equal(params.get("currency"), "usd");
        assert.equal(params.get("method"), "standard");
        return Response.json({
          object: "payout",
          id: payoutID,
          livemode: false,
          amount: 1446,
          currency: "usd",
          status: "pending",
          metadata: {
            cosign_withdrawal_id: withdrawalID,
            cosign_payout_attempt: "1",
          },
        });
      }
      if (route === "/rest/v1/rpc/record_creator_wallet_withdrawal_payout_created") {
        assert.deepEqual(JSON.parse(options.body), {
          p_owner_user_id: ownerID,
          p_request_id: requestID,
          p_connected_account_id: connectedAccountID,
          p_attempt_number: 1,
          p_payout_id: payoutID,
          p_amount_minor: 1446,
          p_currency_code: "USD",
        });
        return Response.json({ payout_state: "pending" });
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });

  const response = await handler(request());
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    ok: true,
    request_id: requestID,
    status: "requested",
    payout_state: "pending",
    amount_minor: 1500,
    payout_amount_minor: 1446,
    currency_code: "USD",
  });
  const stripeCalls = calls.filter(({ address }) => address.startsWith("https://api.stripe.com/"));
  assert.deepEqual(stripeCalls.map(({ address }) => routeOf(address)), [
    "/v1/balance_settings", "/v1/transfers", "/v1/balance", "/v1/payouts",
  ]);
  assert.equal(stripeCalls[0].options.headers["Stripe-Account"], connectedAccountID);
  assert.equal(stripeCalls[1].options.headers["Idempotency-Key"],
    `cosign_creator_withdrawal_transfer_${requestID}_1`);
});

test("keeps the withdrawal reserved without a payout until the connected Test balance is available", async () => {
  const calls = [];
  const handler = createStripeTestCreatorWithdrawalHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      calls.push(address);
      const route = routeOf(address);
      if (route === "/auth/v1/user") return Response.json({ id: ownerID });
      if (route === "/rest/v1/rpc/begin_creator_wallet_withdrawal_payout") {
        return Response.json(claim({ stripe_transfer_id: transferID }));
      }
      if (address === "https://api.stripe.com/v1/balance_settings") {
        return Response.json({
          object: "balance_settings",
          payments: { payouts: { schedule: { interval: "manual" }, status: "enabled" } },
        });
      }
      if (address === "https://api.stripe.com/v1/balance") {
        return Response.json({
          object: "balance",
          livemode: false,
          available: [{ currency: "usd", amount: 1000 }],
        });
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });

  const response = await handler(request());
  assert.equal(response.status, 202);
  assert.deepEqual(await response.json(), {
    ok: true,
    request_id: requestID,
    status: "requested",
    payout_state: "processing",
    amount_minor: 1500,
    payout_amount_minor: 1446,
    currency_code: "USD",
  });
  assert.equal(calls.includes("https://api.stripe.com/v1/payouts"), false);
});

test("rejects a live-mode Transfer response and never creates a connected payout", async () => {
  const calls = [];
  const handler = createStripeTestCreatorWithdrawalHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      calls.push(address);
      const route = routeOf(address);
      if (route === "/auth/v1/user") return Response.json({ id: ownerID });
      if (route === "/rest/v1/rpc/begin_creator_wallet_withdrawal_payout") {
        return Response.json(claim());
      }
      if (address === "https://api.stripe.com/v1/balance_settings") {
        return Response.json({
          object: "balance_settings",
          payments: { payouts: { schedule: { interval: "manual" }, status: "enabled" } },
        });
      }
      if (address === "https://api.stripe.com/v1/transfers") {
        return Response.json({
          object: "transfer",
          id: transferID,
          livemode: true,
          amount: 1446,
          currency: "usd",
          destination: connectedAccountID,
          metadata: {
            cosign_withdrawal_id: withdrawalID,
            cosign_payout_attempt: "1",
          },
        });
      }
      if (route === "/rest/v1/rpc/record_creator_wallet_withdrawal_transfer") {
        throw new Error("must not save an unverified Transfer");
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });

  const response = await handler(request());
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "payout_status_unavailable" });
  assert.equal(calls.includes("https://api.stripe.com/v1/payouts"), false);
});
