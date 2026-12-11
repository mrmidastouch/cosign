import assert from "node:assert/strict";
import test from "node:test";
import {
  createStripeTestConnectOnboardingHandler,
  stripeTestConnectInternals,
} from "../../_shared/stripe-test-connect-onboarding.mjs";

const supabaseURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const userID = "a5118cc9-3a10-4be6-939b-0137df11bdc8";
const setup = {
  stripe_account_id: null,
  idempotency_key: "cosign_test_connect_86d69165-f46a-4e7c-ae64-2da6a11f8240",
  should_create: true,
  creation_started_at: "2026-11-04T16:00:00.000Z",
};
const existingAccountSetup = {
  ...setup,
  stripe_account_id: "acct_testCosignCreator123",
  should_create: false,
};

function environment() {
  return {
    COSIGN_STRIPE_TEST_CONNECT_ENABLED: "true",
    COSIGN_STRIPE_TEST_CONNECT_MODE: "test",
    COSIGN_BACKEND_ENV: "staging",
    SUPABASE_URL: supabaseURL,
    SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "sb_publishable_test" }),
    SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_test" }),
    STRIPE_TEST_CONNECT_ONBOARDING_SECRET_KEY: "rk_test_restricted_key_for_tests_1234",
    COSIGN_STRIPE_CONNECT_LINK_STATE_SECRET: "test-only-state-secret-with-more-than-thirty-two-characters",
  };
}

function request() {
  return new Request(`${supabaseURL}/functions/v1/stripe-test-connect-onboarding`, {
    method: "POST",
    headers: {
      authorization: "Bearer staging-user-token",
      "content-type": "application/json",
    },
    body: JSON.stringify({ action: "start" }),
  });
}

function tokenBody(url) {
  const token = new URL(url).searchParams.get("token");
  assert.ok(token, "Stripe URL must carry its signed return token");
  const [payload] = token.split(".");
  return JSON.parse(Buffer.from(payload, "base64url").toString("utf8"));
}

function accountLinkParams(options) {
  return new URLSearchParams(options.body);
}

function connectedAccountResponse() {
  return Response.json({
    object: "account",
    id: "acct_testCosignCreator123",
    country: "US",
    details_submitted: false,
    payouts_enabled: false,
    capabilities: { transfers: "inactive" },
    requirements: { currently_due: [] },
  });
}

test("carries one opaque handoff through start, link refresh, and a safe Back to Wallet return", async () => {
  const stripeLinkBodies = [];
  let createdLinks = 0;
  const handler = createStripeTestConnectOnboardingHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      if (address.endsWith("/auth/v1/user")) return Response.json({ id: userID });
      if (address.endsWith("/rpc/begin_creator_stripe_test_connect_setup")) {
        return Response.json([existingAccountSetup]);
      }
      if (address.endsWith("/rpc/get_creator_stripe_test_connect_material")) {
        return Response.json([{ stripe_account_id: "acct_testCosignCreator123" }]);
      }
      if (address.endsWith("/rpc/update_creator_stripe_test_connect_status")) return Response.json([true]);
      if (address === "https://api.stripe.com/v1/accounts/acct_testCosignCreator123") {
        return connectedAccountResponse();
      }
      if (address === "https://api.stripe.com/v1/account_links") {
        stripeLinkBodies.push(accountLinkParams(options));
        createdLinks += 1;
        return Response.json({
          object: "account_link",
          url: `https://connect.stripe.com/setup/s/test-safe-link-${createdLinks}`,
          expires_at: Math.floor(Date.now() / 1000) + 3600,
        });
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });

  const startResponse = await handler(request());
  const startBody = await startResponse.json();
  assert.equal(startResponse.status, 200);
  assert.equal(startBody.ok, true);
  assert.match(startBody.handoff_id, /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i);
  assert.equal(new URL(startBody.url).origin, "https://connect.stripe.com");
  assert.equal(stripeLinkBodies.length, 1);

  const originalRefreshURL = stripeLinkBodies[0].get("refresh_url");
  const originalReturnURL = stripeLinkBodies[0].get("return_url");
  assert.deepEqual(tokenBody(originalRefreshURL), {
    sub: userID,
    purpose: "refresh",
    exp: tokenBody(originalReturnURL).exp,
    nonce: tokenBody(originalRefreshURL).nonce,
    handoff_id: startBody.handoff_id,
  });
  assert.equal(tokenBody(originalReturnURL).purpose, "return");
  assert.equal(tokenBody(originalReturnURL).handoff_id, startBody.handoff_id);

  const refreshResponse = await handler(new Request(originalRefreshURL));
  assert.equal(refreshResponse.status, 303);
  assert.equal(new URL(refreshResponse.headers.get("location")).origin, "https://connect.stripe.com");
  assert.equal(stripeLinkBodies.length, 2);
  const rotatedReturnURL = stripeLinkBodies[1].get("return_url");
  assert.equal(tokenBody(stripeLinkBodies[1].get("refresh_url")).handoff_id, startBody.handoff_id);
  assert.equal(tokenBody(rotatedReturnURL).handoff_id, startBody.handoff_id);

  const returnResponse = await handler(new Request(rotatedReturnURL));
  const html = await returnResponse.text();
  assert.equal(returnResponse.status, 200);
  assert.match(html, new RegExp(`<a href="com\\.join-cosign\\.ios://stripe-payout/setup-return\\?handoff_id=${startBody.handoff_id}">Back to Wallet</a>`));
  const [, handoffURL] = /<a href="([^"]+)">Back to Wallet<\/a>/.exec(html) ?? [];
  assert.ok(handoffURL);
  const handoffLink = new URL(handoffURL);
  assert.equal(handoffLink.href, `com.join-cosign.ios://stripe-payout/setup-return?handoff_id=${startBody.handoff_id}`);
  assert.deepEqual([...handoffLink.searchParams.keys()], ["handoff_id"]);
  assert.equal((html.match(/Back to Wallet/g) ?? []).length, 1);
  assert.equal(html.includes("token="), false);
  assert.equal(html.includes(userID), false);
  assert.equal(html.includes("acct_testCosignCreator123"), false);
  assert.equal(html.includes("handoff_id=") && html.includes(startBody.handoff_id), true);
  assert.equal(returnResponse.headers.get("cache-control"), "no-store");
  assert.equal(returnResponse.headers.get("referrer-policy"), "no-referrer");
});

test("signed return tokens reject tampering, expiry, and the wrong purpose; legacy tokens remain manual", async () => {
  const config = stripeTestConnectInternals.runtimeConfig(environment());
  const now = Date.now();
  const handoffID = "f5d16627-49f9-48aa-b328-d0d6f6bc6789";
  const signed = await stripeTestConnectInternals.createLinkToken(
    config, userID, "return", now, handoffID,
  );
  assert.deepEqual(await stripeTestConnectInternals.verifyLinkToken(config, signed, "return", now), {
    userID,
    handoffID,
  });
  const [payload, signature] = signed.split(".");
  const changedSignature = `${signature[0] === "A" ? "B" : "A"}${signature.slice(1)}`;
  assert.equal(await stripeTestConnectInternals.verifyLinkToken(
    config, `${payload}.${changedSignature}`, "return", now,
  ), null);
  assert.equal(await stripeTestConnectInternals.verifyLinkToken(config, signed, "refresh", now), null);
  assert.equal(await stripeTestConnectInternals.verifyLinkToken(
    config, signed, "return", now + 31 * 60 * 1000,
  ), null);

  const legacyToken = await stripeTestConnectInternals.createLinkToken(config, userID, "return", now);
  const legacyRefreshToken = await stripeTestConnectInternals.createLinkToken(config, userID, "refresh", now);
  assert.deepEqual(await stripeTestConnectInternals.verifyLinkToken(
    config, legacyToken, "return", now,
  ), { userID, handoffID: null });

  let legacyRotatedReturnURL = null;
  const handler = createStripeTestConnectOnboardingHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      if (address.endsWith("/rpc/get_creator_stripe_test_connect_material")) {
        return Response.json([{ stripe_account_id: "acct_testCosignCreator123" }]);
      }
      if (address === "https://api.stripe.com/v1/accounts/acct_testCosignCreator123") {
        return connectedAccountResponse();
      }
      if (address.endsWith("/rpc/update_creator_stripe_test_connect_status")) return Response.json([true]);
      if (address === "https://api.stripe.com/v1/account_links") {
        legacyRotatedReturnURL = accountLinkParams(options).get("return_url");
        return Response.json({
          object: "account_link",
          url: "https://connect.stripe.com/setup/s/legacy-refresh-link",
          expires_at: Math.floor(Date.now() / 1000) + 3600,
        });
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });
  const legacyRefresh = await handler(new Request(
    `${supabaseURL}/functions/v1/stripe-test-connect-onboarding/refresh?token=${encodeURIComponent(legacyRefreshToken)}`,
  ));
  assert.equal(legacyRefresh.status, 303);
  assert.ok(legacyRotatedReturnURL);
  assert.equal(Object.hasOwn(tokenBody(legacyRotatedReturnURL), "handoff_id"), false);

  const legacyReturn = await handler(new Request(
    legacyRotatedReturnURL,
  ));
  const legacyHTML = await legacyReturn.text();
  assert.equal(legacyReturn.status, 200);
  assert.equal(legacyHTML.includes("Back to Wallet"), false);
  assert.equal(legacyHTML.includes("setup-return?handoff_id="), false);
});

test("reports a missing connected-account permission without leaking Stripe details", async () => {
  const requests = [];
  const handler = createStripeTestConnectOnboardingHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      requests.push({ address, options });
      if (address.endsWith("/auth/v1/user")) {
        return Response.json({ id: userID });
      }
      if (address.endsWith("/rpc/begin_creator_stripe_test_connect_setup")) {
        return Response.json([setup]);
      }
      if (address === "https://api.stripe.com/v1/accounts") {
        return Response.json({
          error: {
            type: "invalid_request_error",
            code: "more_permissions_required",
            required_permission: "connected_account_write",
            message: "private Stripe diagnostic text must not reach the app",
          },
        }, { status: 403, headers: { "request-id": "req_test_safe" } });
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });

  const response = await handler(request());
  const body = await response.json();
  assert.equal(response.status, 409);
  assert.deepEqual(body, { error: "payout_setup_permission_required" });
  assert.equal(JSON.stringify(body).includes("private Stripe diagnostic text"), false);
  assert.equal(requests.some(({ address }) => address.endsWith("/rpc/bind_creator_stripe_test_connect_account")), false);
  assert.equal(requests.filter(({ address }) => address === "https://api.stripe.com/v1/accounts").length, 1);
});

test("keeps unrelated Stripe account-creation failures generic and retryable", async () => {
  const handler = createStripeTestConnectOnboardingHandler({
    env: environment(),
    fetcher: async (url) => {
      const address = String(url);
      if (address.endsWith("/auth/v1/user")) return Response.json({ id: userID });
      if (address.endsWith("/rpc/begin_creator_stripe_test_connect_setup")) return Response.json([setup]);
      if (address === "https://api.stripe.com/v1/accounts") {
        return Response.json({ error: { code: "account_country_invalid" } }, { status: 403 });
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });

  const response = await handler(request());
  assert.equal(response.status, 502);
  assert.deepEqual(await response.json(), { error: "payout_setup_failed" });
});

test("reuses the existing Test connected account and returns a safe hosted onboarding link", async () => {
  const requests = [];
  const handler = createStripeTestConnectOnboardingHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      requests.push({ address, method: options.method ?? "GET" });
      if (address.endsWith("/auth/v1/user")) return Response.json({ id: userID });
      if (address.endsWith("/rpc/begin_creator_stripe_test_connect_setup")) {
        return Response.json([existingAccountSetup]);
      }
      if (address.endsWith("/rpc/update_creator_stripe_test_connect_status")) {
        return Response.json([true]);
      }
      if (address === "https://api.stripe.com/v1/accounts/acct_testCosignCreator123") {
        return Response.json({
          object: "account",
          id: "acct_testCosignCreator123",
          country: "US",
          details_submitted: false,
          payouts_enabled: false,
          capabilities: { transfers: "inactive" },
          requirements: { currently_due: [] },
        });
      }
      if (address === "https://api.stripe.com/v1/account_links") {
        return Response.json({
          object: "account_link",
          url: "https://connect.stripe.com/setup/s/test-safe-link",
          expires_at: Math.floor(Date.now() / 1000) + 3600,
        });
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });

  const response = await handler(request());
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.ok, true);
  assert.equal(new URL(body.url).origin, "https://connect.stripe.com");
  assert.ok(Date.parse(body.expires_at) > Date.now());
  assert.equal(requests.some(({ address, method }) => address === "https://api.stripe.com/v1/accounts" && method === "POST"), false);
  assert.equal(requests.some(({ address }) => address.endsWith("/rpc/bind_creator_stripe_test_connect_account")), false);
});

test("keeps an account-link failure generic and does not create a duplicate account", async () => {
  const requests = [];
  const handler = createStripeTestConnectOnboardingHandler({
    env: environment(),
    fetcher: async (url, options = {}) => {
      const address = String(url);
      requests.push({ address, method: options.method ?? "GET" });
      if (address.endsWith("/auth/v1/user")) return Response.json({ id: userID });
      if (address.endsWith("/rpc/begin_creator_stripe_test_connect_setup")) {
        return Response.json([existingAccountSetup]);
      }
      if (address.endsWith("/rpc/update_creator_stripe_test_connect_status")) return Response.json([true]);
      if (address === "https://api.stripe.com/v1/accounts/acct_testCosignCreator123") {
        return Response.json({
          object: "account",
          id: "acct_testCosignCreator123",
          country: "US",
          details_submitted: false,
          payouts_enabled: false,
          capabilities: { transfers: "inactive" },
          requirements: { currently_due: [] },
        });
      }
      if (address === "https://api.stripe.com/v1/account_links") {
        return Response.json({ error: { code: "account_link_creation_failed", message: "private provider detail" } }, { status: 403 });
      }
      throw new Error(`Unexpected request: ${address}`);
    },
  });

  const response = await handler(request());
  const body = await response.json();
  assert.equal(response.status, 502);
  assert.deepEqual(body, { error: "payout_setup_failed" });
  assert.equal(JSON.stringify(body).includes("private provider detail"), false);
  assert.equal(requests.some(({ address, method }) => address === "https://api.stripe.com/v1/accounts" && method === "POST"), false);
});
