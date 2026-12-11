import assert from "node:assert/strict";
import test from "node:test";
import { createStripeLivePaymentIntentHandler } from "../../_shared/stripe-payment-intent.mjs";
import {
  createStripeTestPaymentIntentHandler,
  stripeTestPaymentIntentTargetAllowed,
} from "../../_shared/stripe-test-payment-intent.mjs";

const supabaseURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const userID = "d73a76ce-c79f-4334-9cee-2b409eb1b4fe";
const obligationID = "a8c8b6b0-c4f3-4a16-8b4a-a22d26d3b4be";
const quoteID = "04a8cd0e-6de5-4f8c-bdad-f3e9fb18b802";
const idempotencyKey = "cosign_staging_pi_567f2c91-8e8c-48b9-96aa-944175028bd0";
const now = Date.parse("2026-10-28T16:00:00.000Z");
const reservation = {
  obligation_id: obligationID,
  contract_version: 4,
  amount_minor: 12500,
  currency_code: "USD",
  idempotency_key: idempotencyKey,
  payment_intent_id: null,
  payment_intent_status: null,
  created_at: new Date(now).toISOString(),
  quote_id: quoteID,
  cosign_fee_minor: 500,
  stripe_processing_fee_minor: 400,
  brand_total_minor: 13400,
  fee_schedule_reference: "qa-usd-2026-10",
};
const stripeIntent = {
  id: "pi_test123",
  object: "payment_intent",
  amount: 13400,
  currency: "usd",
  livemode: false,
  status: "requires_payment_method",
  client_secret: "pi_test123_secret_never_return_this",
  metadata: {
    cosign_obligation_id: obligationID,
    cosign_contract_version: "4",
    cosign_payment_quote_id: quoteID,
  },
};

function environment(overrides = {}) {
  return {
    COSIGN_STRIPE_TEST_PAYMENT_INTENT_ENABLED: "true",
    COSIGN_STRIPE_TEST_PAYMENT_INTENT_MODE: "test",
    COSIGN_BACKEND_ENV: "staging",
    SUPABASE_URL: supabaseURL,
    SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "sb_publishable_test" }),
    SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_test" }),
    STRIPE_TEST_SECRET_KEY: "rk_test_unit_test_secret_key_123456",
    ...overrides,
  };
}

function request(body = { obligation_id: obligationID }, headers = {}) {
  return new Request(`${supabaseURL}/functions/v1/stripe-test-payment-intent`, {
    method: "POST",
    headers: {
      authorization: "Bearer user_access_token",
      "content-type": "application/json",
      ...headers,
    },
    body: JSON.stringify(body),
  });
}

function standardFetch({
  begin = reservation,
  intent = stripeIntent,
  retrievedIntent = intent,
  bind = [{
    obligation_id: obligationID,
    payment_intent_id: stripeIntent.id,
    payment_intent_status: stripeIntent.status,
    amount_minor: reservation.amount_minor,
    currency_code: reservation.currency_code,
    quote_id: reservation.quote_id,
    cosign_fee_minor: reservation.cosign_fee_minor,
    stripe_processing_fee_minor: reservation.stripe_processing_fee_minor,
    brand_total_minor: reservation.brand_total_minor,
    fee_schedule_reference: reservation.fee_schedule_reference,
  }],
  onStripe,
  onBind,
  onRetrieve,
} = {}) {
  return async (url, options = {}) => {
    const address = String(url);
    if (address.endsWith("/auth/v1/user")) {
      assert.equal(options.headers.Authorization, "Bearer user_access_token");
      return Response.json({ id: userID });
    }
    if (address.endsWith("/rpc/quote_my_stripe_test_payment_intent")) {
      assert.equal(options.headers.Authorization, "Bearer user_access_token");
      assert.deepEqual(JSON.parse(options.body), { p_obligation_id: obligationID });
      return Response.json(begin === null ? [] : [begin]);
    }
    if (address === "https://api.stripe.com/v1/payment_intents") {
      onStripe?.(options);
      return Response.json(intent, { status: intent === null ? 503 : 200 });
    }
    if (address.startsWith("https://api.stripe.com/v1/payment_intents/")) {
      onRetrieve?.(address, options);
      return Response.json(retrievedIntent, { status: retrievedIntent === null ? 404 : 200 });
    }
    if (address.endsWith("/rpc/bind_stripe_test_payment_intent_fee_quote")) {
      onBind?.(options);
      assert.equal(options.headers.apikey, "sb_secret_test");
      assert.equal(options.headers.Authorization, undefined);
      return Response.json(bind, { status: bind === null ? 503 : 200 });
    }
    throw new Error(`Unexpected request: ${address}`);
  };
}

test("accepts only the explicitly enabled Staging Test-mode project", () => {
  const target = {
    enabled: "true", mode: "test", backendEnvironment: "staging", supabaseURL,
  };
  assert.equal(stripeTestPaymentIntentTargetAllowed(target), true);
  assert.equal(stripeTestPaymentIntentTargetAllowed({ ...target, enabled: "false" }), false);
  assert.equal(stripeTestPaymentIntentTargetAllowed({ ...target, mode: "live" }), false);
  assert.equal(stripeTestPaymentIntentTargetAllowed({ ...target, backendEnvironment: "production" }), false);
  assert.equal(stripeTestPaymentIntentTargetAllowed({ ...target, supabaseURL: "https://other.supabase.co" }), false);
  assert.equal(stripeTestPaymentIntentTargetAllowed({ ...target, supabaseURL: "http://uezrfdruqotvwzlzglqi.supabase.co" }), false);
});

test("disabled by default and rejects unauthenticated, oversized, and caller-priced input", async () => {
  let calls = 0;
  const disabled = createStripeTestPaymentIntentHandler({ env: environment({
    COSIGN_STRIPE_TEST_PAYMENT_INTENT_ENABLED: "false",
  }), fetcher: async () => { calls += 1; throw new Error("unexpected network"); }, now: () => now });
  assert.equal((await disabled(request())).status, 404);
  assert.equal(calls, 0);

  const handler = createStripeTestPaymentIntentHandler({
    env: environment(), fetcher: async () => { calls += 1; throw new Error("unexpected network"); }, now: () => now,
  });
  assert.equal((await handler(request({ obligation_id: obligationID, amount_minor: 1 }))).status, 400);
  assert.equal((await handler(request({ obligation_id: obligationID }, { authorization: "" }))).status, 401);
  assert.equal((await handler(request({ obligation_id: obligationID }, { "content-type": "text/plain" }))).status, 415);
  assert.equal(calls, 0);
});

test("derives a Test-mode unconfirmed intent from the authorized reservation and binds it once", async () => {
  let stripeRequest;
  let bindingRequest;
  const handler = createStripeTestPaymentIntentHandler({
    env: environment(), fetcher: standardFetch({
      onStripe(options) { stripeRequest = options; },
      onBind(options) { bindingRequest = JSON.parse(options.body); },
    }), now: () => now,
  });
  const response = await handler(request());
  assert.equal(response.status, 201);
  const body = await response.json();
  assert.deepEqual(body, {
    ok: true,
    mode: "test",
    obligation_id: obligationID,
    payment_intent_id: stripeIntent.id,
    quote_id: quoteID,
    status: "requires_payment_method",
    amount_minor: 12500,
    cosign_fee_minor: 500,
    stripe_processing_fee_minor: 400,
    brand_total_minor: 13400,
    fee_schedule_reference: "qa-usd-2026-10",
    currency_code: "USD",
  });
  assert.equal(JSON.stringify(body).includes("client_secret"), false);
  assert.equal(stripeRequest.headers.Authorization, "Bearer rk_test_unit_test_secret_key_123456");
  assert.equal(stripeRequest.headers["Idempotency-Key"], idempotencyKey);
  const stripeParams = new URLSearchParams(stripeRequest.body);
  assert.equal(stripeParams.get("amount"), "13400");
  assert.equal(stripeParams.get("currency"), "usd");
  assert.equal(stripeParams.get("metadata[cosign_obligation_id]"), obligationID);
  assert.equal(stripeParams.get("metadata[cosign_contract_version]"), "4");
  assert.equal(stripeParams.get("metadata[cosign_payment_quote_id]"), quoteID);
  for (const forbidden of ["confirm", "payment_method", "transfer_data[destination]", "application_fee_amount", "on_behalf_of"]) {
    assert.equal(stripeParams.has(forbidden), false, `did not choose the ${forbidden} funds-flow option`);
  }
  assert.deepEqual(bindingRequest, {
    p_obligation_id: obligationID,
    p_quote_id: quoteID,
    p_payment_intent_id: stripeIntent.id,
    p_charge_amount_minor: 13400,
    p_currency_code: "USD",
    p_payment_intent_status: "requires_payment_method",
    p_livemode: false,
    p_metadata_obligation_id: obligationID,
    p_metadata_contract_version: 4,
    p_metadata_quote_id: quoteID,
  });
});

test("collect returns the short-lived secret only behind the separate Staging Test-mode gate", async () => {
  let stripeRequest;
  const handler = createStripeTestPaymentIntentHandler({
    env: environment({
      COSIGN_STRIPE_TEST_PAYMENT_COLLECTION_ENABLED: "true",
      STRIPE_TEST_PUBLISHABLE_KEY: "pk_test_public123",
    }),
    fetcher: standardFetch({ onStripe(options) { stripeRequest = options; } }),
    now: () => now,
  });
  const response = await handler(request({ obligation_id: obligationID, action: "collect" }));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    ok: true,
    mode: "test",
    obligation_id: obligationID,
    payment_intent_id: stripeIntent.id,
    quote_id: quoteID,
    status: "requires_payment_method",
    amount_minor: 12500,
    cosign_fee_minor: 500,
    stripe_processing_fee_minor: 400,
    brand_total_minor: 13400,
    fee_schedule_reference: "qa-usd-2026-10",
    currency_code: "USD",
    client_secret: stripeIntent.client_secret,
    publishable_key: "pk_test_public123",
  });
  const stripeParams = new URLSearchParams(stripeRequest.body);
  for (const forbidden of ["confirm", "payment_method", "transfer_data[destination]", "application_fee_amount", "on_behalf_of"]) {
    assert.equal(stripeParams.has(forbidden), false, `did not move funds using ${forbidden}`);
  }

  let calls = 0;
  const disabled = createStripeTestPaymentIntentHandler({
    env: environment({ STRIPE_TEST_PUBLISHABLE_KEY: "pk_test_public123" }),
    fetcher: async () => { calls += 1; throw new Error("collection gate should fail before network"); },
    now: () => now,
  });
  assert.equal((await disabled(request({ obligation_id: obligationID, action: "collect" }))).status, 404);
  assert.equal(calls, 0);

  const missingKey = createStripeTestPaymentIntentHandler({
    env: environment({ COSIGN_STRIPE_TEST_PAYMENT_COLLECTION_ENABLED: "true" }),
    fetcher: async () => { calls += 1; throw new Error("key validation should fail before network"); },
    now: () => now,
  });
  assert.equal((await missingKey(request({ obligation_id: obligationID, action: "collect" }))).status, 503);
  assert.equal(calls, 0);
});

test("prepare verifies the saved Test quote without SDK credentials before explicit collection", async () => {
  const saved = {
    obligation_id: obligationID.toUpperCase(),
    expected_quote_id: quoteID.toUpperCase(),
    expected_payment_intent_id: stripeIntent.id,
  };
  const publishableKey = "pk_test_public123";
  const retrieved = [];
  const fetcher = standardFetch({
    begin: {
      ...reservation, payment_intent_id: stripeIntent.id, payment_intent_status: stripeIntent.status,
    },
    onStripe() { assert.fail("reviewing a saved checkout must not create an intent"); },
    onBind() { assert.fail("reviewing a saved checkout must not bind an intent"); },
    onRetrieve(address, options) { retrieved.push([address, options.method]); },
  });
  const handler = createStripeTestPaymentIntentHandler({
    env: environment({
      COSIGN_STRIPE_TEST_PAYMENT_COLLECTION_ENABLED: "true",
      STRIPE_TEST_PUBLISHABLE_KEY: publishableKey,
    }),
    fetcher,
    now: () => now,
  });
  const review = await handler(request({ ...saved, action: "prepare" }));
  assert.equal(review.status, 200);
  const safeQuote = await review.json();
  assert.deepEqual(safeQuote, {
    ok: true,
    mode: "test",
    obligation_id: obligationID,
    payment_intent_id: stripeIntent.id,
    quote_id: quoteID,
    status: stripeIntent.status,
    amount_minor: reservation.amount_minor,
    cosign_fee_minor: reservation.cosign_fee_minor,
    stripe_processing_fee_minor: reservation.stripe_processing_fee_minor,
    brand_total_minor: reservation.brand_total_minor,
    fee_schedule_reference: reservation.fee_schedule_reference,
    currency_code: reservation.currency_code,
  });
  assert.deepEqual(retrieved, []);

  const collectionDisabled = createStripeTestPaymentIntentHandler({ env: environment(), fetcher, now: () => now });
  const reviewWithoutSDK = await collectionDisabled(request({ ...saved, action: "prepare" }));
  assert.equal(reviewWithoutSDK.status, 200);
  assert.deepEqual(await reviewWithoutSDK.json(), safeQuote);
  assert.equal((await collectionDisabled(request({ ...saved, action: "collect" }))).status, 404);
  assert.deepEqual(retrieved, []);

  const collect = await handler(request({ ...saved, action: "collect" }));
  assert.equal(collect.status, 200);
  assert.equal(collect.headers.get("Cache-Control"), "no-store");
  assert.deepEqual(await collect.json(), {
    ...safeQuote, client_secret: stripeIntent.client_secret, publishable_key: publishableKey,
  });
  assert.deepEqual(retrieved, [[`https://api.stripe.com/v1/payment_intents/${stripeIntent.id}`, "GET"]]);
});

test("verifying a reviewed checkout retrieves only the same bound Test intent", async () => {
  const review = {
    obligation_id: obligationID.toUpperCase(), action: "collect",
    expected_quote_id: quoteID.toUpperCase(), expected_payment_intent_id: stripeIntent.id,
  };
  const bound = {
    ...reservation, payment_intent_id: stripeIntent.id,
    payment_intent_status: "requires_payment_method",
  };
  const env = environment({
    COSIGN_STRIPE_TEST_PAYMENT_COLLECTION_ENABLED: "true",
    STRIPE_TEST_PUBLISHABLE_KEY: "pk_test_public123",
  });
  let retrieved = 0;
  const handler = createStripeTestPaymentIntentHandler({
    env,
    fetcher: standardFetch({
      begin: bound,
      onStripe() { assert.fail("a review check must not create an intent"); },
      onBind() { assert.fail("a review check must not bind a new intent"); },
      onRetrieve(address, options) {
        retrieved += 1;
        assert.equal(address, `https://api.stripe.com/v1/payment_intents/${stripeIntent.id}`);
        assert.equal(options.method, "GET");
      },
    }),
    now: () => now,
  });
  const success = await handler(request(review));
  assert.equal(success.status, 200);
  assert.equal((await success.json()).payment_intent_id, stripeIntent.id);
  assert.equal(retrieved, 1);

  for (const action of ["prepare", "collect"]) {
    for (const changed of [
      { ...review, action, expected_quote_id: userID },
      { ...review, action, expected_payment_intent_id: "pi_another" },
    ]) {
      const response = await handler(request(changed));
      assert.equal(response.status, 409);
      assert.deepEqual(await response.json(), { error: "test_payment_review_changed" });
    }
  }
  assert.equal(retrieved, 1, "changed reviews must stop before Stripe");

  const unbound = createStripeTestPaymentIntentHandler({
    env,
    fetcher: standardFetch({
      onStripe() { assert.fail("a missing binding must not create an intent during review"); },
      onRetrieve() { assert.fail("the reviewed Stripe intent must be bound"); },
    }),
    now: () => now,
  });
  for (const action of ["prepare", "collect"]) {
    const response = await unbound(request({ ...review, action }));
    assert.equal(response.status, 409);
    assert.deepEqual(await response.json(), { error: "test_payment_review_changed" });
  }

  const settled = createStripeTestPaymentIntentHandler({
    env,
    fetcher: standardFetch({ begin: bound, retrievedIntent: { ...stripeIntent, status: "succeeded" } }),
    now: () => now,
  });
  const response = await settled(request(review));
  assert.equal(response.status, 409);
  assert.deepEqual(await response.json(), { error: "test_payment_not_collectable" });
});

test("an incomplete reviewed checkout is rejected before auth or Stripe calls", async () => {
  const handler = createStripeTestPaymentIntentHandler({
    env: environment({
      COSIGN_STRIPE_TEST_PAYMENT_COLLECTION_ENABLED: "true",
      STRIPE_TEST_PUBLISHABLE_KEY: "pk_test_public123",
    }),
    fetcher: async () => assert.fail("invalid review data reached the network"),
  });
  for (const action of ["prepare", "collect"]) {
    for (const expected of [{ expected_quote_id: quoteID }, { expected_payment_intent_id: stripeIntent.id }]) {
      const response = await handler(request({ obligation_id: obligationID, action, ...expected }));
      assert.equal(response.status, 400);
      assert.deepEqual(await response.json(), { error: "invalid_request" });
    }
  }
});

test("Live prepare still rejects a reviewed pair before auth or Stripe calls", async () => {
  const liveBackend = "https://hecmarjdbxnconcipnxp.supabase.co";
  const handler = createStripeLivePaymentIntentHandler({
    env: {
      COSIGN_STRIPE_LIVE_PAYMENT_INTENT_ENABLED: "true",
      COSIGN_STRIPE_LIVE_PAYMENT_INTENT_MODE: "live",
      COSIGN_BACKEND_ENV: "production",
      SUPABASE_URL: liveBackend,
      SUPABASE_ANON_KEY: "sb_publishable_unit_fixture",
      SUPABASE_SERVICE_ROLE_KEY: "sb_secret_unit_fixture",
      STRIPE_LIVE_SECRET_KEY: "rk_live_unit_test_secret_key_123456",
    },
    fetcher: async () => assert.fail("an exact Live prepare request reached the network"),
  });
  const response = await handler(new Request(`${liveBackend}/functions/v1/stripe-live-payment-intent`, {
    method: "POST",
    headers: { "content-type": "application/json", authorization: "Bearer unit_fixture" },
    body: JSON.stringify({
      obligation_id: obligationID, action: "prepare",
      expected_quote_id: quoteID, expected_payment_intent_id: stripeIntent.id,
    }),
  }));
  assert.equal(response.status, 400);
  assert.deepEqual(await response.json(), { error: "invalid_request" });
});

test("collect retrieves only the already-bound intent and rejects a mismatched Stripe result", async () => {
  const boundReservation = {
    ...reservation,
    payment_intent_id: stripeIntent.id,
    payment_intent_status: "requires_payment_method",
  };
  let retrieved = 0;
  const handler = createStripeTestPaymentIntentHandler({
    env: environment({
      COSIGN_STRIPE_TEST_PAYMENT_COLLECTION_ENABLED: "true",
      STRIPE_TEST_PUBLISHABLE_KEY: "pk_test_public123",
    }),
    fetcher: standardFetch({
      begin: boundReservation,
      retrievedIntent: { ...stripeIntent, status: "requires_action" },
      onStripe() { assert.fail("must not create a second PaymentIntent"); },
      onRetrieve(address, options) {
        retrieved += 1;
        assert.equal(address, `https://api.stripe.com/v1/payment_intents/${stripeIntent.id}`);
        assert.equal(options.method, "GET");
      },
    }),
    now: () => now + 60_000,
  });
  const response = await handler(request({ obligation_id: obligationID, action: "collect" }));
  assert.equal(response.status, 200);
  assert.equal((await response.json()).status, "requires_action");
  assert.equal(retrieved, 1);

  const unsafe = createStripeTestPaymentIntentHandler({
    env: environment({
      COSIGN_STRIPE_TEST_PAYMENT_COLLECTION_ENABLED: "true",
      STRIPE_TEST_PUBLISHABLE_KEY: "pk_test_public123",
    }),
    fetcher: standardFetch({ begin: boundReservation, retrievedIntent: { ...stripeIntent, livemode: true } }),
    now: () => now + 60_000,
  });
  const rejected = await unsafe(request({ obligation_id: obligationID, action: "collect" }));
  assert.equal(rejected.status, 409);
  assert.equal(JSON.stringify(await rejected.json()).includes("client_secret"), false);
});

test("an exact retry returns the existing bound object without creating a second intent", async () => {
  let stripeCalls = 0;
  const handler = createStripeTestPaymentIntentHandler({
    env: environment(),
    fetcher: standardFetch({ begin: {
      ...reservation,
      payment_intent_id: stripeIntent.id,
      payment_intent_status: stripeIntent.status,
    }, onStripe() { stripeCalls += 1; } }),
    now: () => now + 60_000,
  });
  const first = await handler(request());
  const second = await handler(request());
  assert.equal(first.status, 200);
  assert.deepEqual(await second.json(), await first.json());
  assert.equal(stripeCalls, 0);
});

test("unbound retries reuse the same Stripe key and binding retry after a timeout remains safe", async () => {
  const keys = [];
  let bindCalls = 0;
  const handler = createStripeTestPaymentIntentHandler({
    env: environment(),
    fetcher: standardFetch({
      onStripe(options) { keys.push(options.headers["Idempotency-Key"]); },
      onBind() { bindCalls += 1; },
      bind: null,
    }),
    now: () => now,
  });
  assert.equal((await handler(request())).status, 503);
  const retryHandler = createStripeTestPaymentIntentHandler({
    env: environment(),
    fetcher: standardFetch({
      onStripe(options) { keys.push(options.headers["Idempotency-Key"]); },
      onBind() { bindCalls += 1; },
    }),
    now: () => now + 1_000,
  });
  assert.equal((await retryHandler(request())).status, 201);
  assert.deepEqual(keys, [idempotencyKey, idempotencyKey]);
  assert.equal(bindCalls, 2);
});

test("refuses an unbound reservation after the safe Stripe idempotency window", async () => {
  let stripeCalls = 0;
  const oldReservation = {
    ...reservation,
    created_at: new Date(now - (20 * 60 * 60 * 1000)).toISOString(),
  };
  const handler = createStripeTestPaymentIntentHandler({
    env: environment(),
    fetcher: standardFetch({ begin: oldReservation, onStripe() { stripeCalls += 1; } }),
    now: () => now,
  });
  const response = await handler(request());
  assert.equal(response.status, 409);
  assert.deepEqual(await response.json(), { error: "payment_intent_needs_reconciliation" });
  assert.equal(stripeCalls, 0);
});

test("rejects Stripe responses with mismatched amount, live mode, or obligation metadata before binding", async () => {
  for (const invalid of [
    { ...stripeIntent, amount: 1 },
    { ...stripeIntent, livemode: true },
    { ...stripeIntent, metadata: { ...stripeIntent.metadata, cosign_obligation_id: userID } },
  ]) {
    let bindCalls = 0;
    const handler = createStripeTestPaymentIntentHandler({
      env: environment(), fetcher: standardFetch({ intent: invalid, onBind() { bindCalls += 1; } }), now: () => now,
    });
    assert.equal((await handler(request())).status, 503);
    assert.equal(bindCalls, 0);
  }
});
