import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import test from "node:test";

import {
  createStripeTestWebhookHandler,
  mapStripeTestEvent,
  stripeTestWebhookTargetAllowed,
  verifyStripeTestSignature,
} from "../../_shared/stripe-test-webhook.mjs";

const secret = "whsec_test_secret_for_unit_tests_only";
const supabaseURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const obligationID = "a8c8b6b0-c4f3-4a16-8b4a-a22d26d3b4be";
const quoteID = "04a8cd0e-6de5-4f8c-bdad-f3e9fb18b802";

function signedPayload(payload, timestamp) {
  const signature = createHmac("sha256", secret)
    .update(`${timestamp}.${payload}`)
    .digest("hex");
  return `t=${timestamp},v1=${signature}`;
}

function paymentIntentEvent({ now = Date.now(), ...overrides } = {}) {
  const event = {
    id: "evt_test123",
    object: "event",
    type: "payment_intent.succeeded",
    created: Math.floor(now / 1000) - 1,
    livemode: false,
    data: {
      object: {
        id: "pi_test123",
        object: "payment_intent",
        status: "succeeded",
        livemode: false,
        amount: 13400,
        amount_received: 13400,
        currency: "usd",
        metadata: {
          cosign_obligation_id: obligationID,
          cosign_payment_quote_id: quoteID,
        },
      },
    },
  };
  return { ...event, ...overrides };
}

function environment(overrides = {}) {
  return {
    COSIGN_STRIPE_TEST_WEBHOOK_ENABLED: "true",
    COSIGN_STRIPE_WEBHOOK_MODE: "test",
    COSIGN_BACKEND_ENV: "staging",
    SUPABASE_URL: supabaseURL,
    SUPABASE_SERVICE_ROLE_KEY: "service_role_test_key",
    STRIPE_TEST_WEBHOOK_SECRET: secret,
    ...overrides,
  };
}

function request(payload, timestamp = Math.floor(Date.now() / 1000), headers = {}) {
  return new Request("https://example.invalid/functions/v1/stripe-test-webhook", {
    method: "POST",
    headers: {
      "stripe-signature": signedPayload(payload, timestamp),
      "content-type": "application/json",
      ...headers,
    },
    body: payload,
  });
}

test("allows only explicitly enabled Staging on the pinned Supabase project in Test mode", () => {
  assert.equal(stripeTestWebhookTargetAllowed({
    enabled: "true", mode: "test", backendEnvironment: "staging", supabaseURL,
  }), true);
  assert.equal(stripeTestWebhookTargetAllowed({
    enabled: "false", mode: "test", backendEnvironment: "staging", supabaseURL,
  }), false);
  assert.equal(stripeTestWebhookTargetAllowed({
    enabled: "true", mode: "live", backendEnvironment: "staging", supabaseURL,
  }), false);
  assert.equal(stripeTestWebhookTargetAllowed({
    enabled: "true", mode: "test", backendEnvironment: "production",
    supabaseURL: "https://hecmarjdbxnconcipnxp.supabase.co",
  }), false);
  assert.equal(stripeTestWebhookTargetAllowed({
    enabled: "true", mode: "test", backendEnvironment: "staging",
    supabaseURL: "https://attacker.example",
  }), false);
});

test("Stripe signature verification uses the raw body, accepts rotations, and enforces 5-minute tolerance", async () => {
  const now = Date.now();
  const timestamp = Math.floor(now / 1000);
  const payload = '{"id":"evt_test123"}';
  const signature = signedPayload(payload, timestamp).split(",")[1];
  const rotation = `t=${timestamp},v1=${"0".repeat(64)},${signature}`;
  assert.equal(await verifyStripeTestSignature({
    payload, signatureHeader: rotation, webhookSecret: secret, now,
  }), true);
  assert.equal(await verifyStripeTestSignature({
    payload: `${payload} `, signatureHeader: signature, webhookSecret: secret, now,
  }), false);
  assert.equal(await verifyStripeTestSignature({
    payload,
    signatureHeader: signedPayload(payload, timestamp - 301),
    webhookSecret: secret,
    now,
  }), false);
  assert.equal(await verifyStripeTestSignature({
    payload,
    signatureHeader: signedPayload(payload, timestamp + 301),
    webhookSecret: secret,
    now,
  }), false);
  assert.equal(await verifyStripeTestSignature({
    payload, signatureHeader: "t=1,v0=abcdef", webhookSecret: secret, now,
  }), false);
});

test("maps only a captured Test-mode PaymentIntent to the existing received-funds fact", () => {
  const fixedNow = 1_800_000_000_000;
  const event = paymentIntentEvent({ now: fixedNow });
  const facts = mapStripeTestEvent(event);
  assert.deepEqual(facts, {
    ignored: false,
    obligationID,
    quoteID,
    providerEventID: "evt_test123",
    providerObjectID: "pi_test123",
    eventType: "funds_received",
    occurredAt: new Date(event.created * 1000).toISOString(),
    amountMinor: 13400,
    currencyCode: "USD",
  });
  assert.deepEqual(mapStripeTestEvent({
    ...paymentIntentEvent(), type: "payment_intent.processing",
  }), { ignored: true });
  assert.deepEqual(mapStripeTestEvent({
    ...paymentIntentEvent(),
    data: { object: { ...paymentIntentEvent().data.object, metadata: {} } },
  }), { ignored: true });
  assert.equal(mapStripeTestEvent(paymentIntentEvent({ livemode: true })), null);
  assert.deepEqual(mapStripeTestEvent(paymentIntentEvent({ account: "acct_connected" })), { ignored: true });
  assert.equal(mapStripeTestEvent(paymentIntentEvent({
    data: { object: { ...paymentIntentEvent().data.object, livemode: true } },
  })), null);
  assert.equal(mapStripeTestEvent(paymentIntentEvent({
    data: { object: { ...paymentIntentEvent().data.object, status: "processing" } },
  })), null);
  assert.equal(mapStripeTestEvent(paymentIntentEvent({
    data: { object: { ...paymentIntentEvent().data.object, amount_received: 0 } },
  })), null);
  assert.equal(mapStripeTestEvent(paymentIntentEvent({
    data: { object: { ...paymentIntentEvent().data.object,
      metadata: { cosign_obligation_id: "not-a-uuid" } } },
  })), null);
  assert.equal(mapStripeTestEvent(paymentIntentEvent({
    data: { object: { ...paymentIntentEvent().data.object, id: "not-a-payment-intent" } },
  })), null);
});

test("returns not-found while disabled and never calls the reducer", async () => {
  let reducerCalls = 0;
  const handler = createStripeTestWebhookHandler({
    env: environment({ COSIGN_STRIPE_TEST_WEBHOOK_ENABLED: "false" }),
    fetcher: async () => { reducerCalls += 1; throw new Error("must not call"); },
  });
  const response = await handler(request(JSON.stringify(paymentIntentEvent())));
  assert.equal(response.status, 404);
  assert.deepEqual(await response.json(), { error: "not_found" });
  assert.equal(reducerCalls, 0);
});

test("rejects live-mode, invalid-signature, and browser-origin requests before reducer access", async () => {
  let reducerCalls = 0;
  const handler = createStripeTestWebhookHandler({
    env: environment(),
    fetcher: async () => { reducerCalls += 1; return new Response("[]"); },
  });
  const livePayload = JSON.stringify(paymentIntentEvent({ livemode: true }));
  assert.equal((await handler(request(livePayload))).status, 400);

  const signedBody = JSON.stringify(paymentIntentEvent());
  const invalidSignatureRequest = request(signedBody);
  invalidSignatureRequest.headers.set("stripe-signature", "t=1,v1=bad");
  assert.equal((await handler(invalidSignatureRequest)).status, 400);
  assert.equal((await handler(request(signedBody, Math.floor(Date.now() / 1000), {
    origin: "https://cosign.example",
  }))).status, 403);
  assert.equal(reducerCalls, 0);
});

test("caps streamed request bodies even when Content-Length is absent", async () => {
  let reducerCalls = 0;
  let streamCancelled = false;
  const handler = createStripeTestWebhookHandler({
    env: environment(),
    fetcher: async () => { reducerCalls += 1; throw new Error("must not call"); },
  });
  const body = new ReadableStream({
    pull(controller) {
      controller.enqueue(new Uint8Array(256 * 1024 + 1));
    },
    cancel() {
      streamCancelled = true;
    },
  });
  const streamedRequest = new Request("https://example.invalid/functions/v1/stripe-test-webhook", {
    method: "POST",
    headers: { "stripe-signature": signedPayload("", Math.floor(Date.now() / 1000)) },
    body,
    duplex: "half",
  });

  const response = await handler(streamedRequest);
  assert.equal(response.status, 413);
  assert.deepEqual(await response.json(), { error: "payload_too_large" });
  assert.equal(streamCancelled, true);
  assert.equal(reducerCalls, 0);
});

test("passes the same Stripe event identity and raw-payload digest to the reducer on replay", async () => {
  const payload = JSON.stringify(paymentIntentEvent());
  const rpcCalls = [];
  let rpcAttempt = 0;
  const handler = createStripeTestWebhookHandler({
    env: environment(),
    fetcher: async (url, options) => {
      rpcCalls.push({ url, body: JSON.parse(options.body) });
      return new Response(JSON.stringify([{ duplicate: rpcAttempt++ > 0 }]), {
        status: 200,
        headers: { "content-type": "application/json" },
      });
    },
  });
  const first = await handler(request(payload));
  const second = await handler(request(payload));
  assert.equal(first.status, 200);
  assert.equal(second.status, 200);
  assert.deepEqual(await first.json(), { received: true, duplicate: false });
  assert.deepEqual(await second.json(), { received: true, duplicate: true });
  assert.equal(rpcCalls.length, 2);
  assert.deepEqual(rpcCalls[0].body, rpcCalls[1].body);
  assert.equal(rpcCalls[0].body.p_obligation_id, obligationID);
  assert.equal(rpcCalls[0].body.p_quote_id, quoteID);
  assert.equal(rpcCalls[0].body.p_provider_event_id, "evt_test123");
  assert.equal(rpcCalls[0].body.p_provider_object_id, "pi_test123");
  assert.equal(rpcCalls[0].body.p_amount_minor, 13400);
  assert.equal(rpcCalls[0].body.p_currency_code, "USD");
  assert.equal(rpcCalls[0].body.p_occurred_at,
    new Date(JSON.parse(payload).created * 1000).toISOString());
  assert.match(rpcCalls[0].body.p_payload_sha256, /^[0-9a-f]{64}$/);
  assert.equal(rpcCalls[0].url,
    `${supabaseURL}/rest/v1/rpc/apply_verified_stripe_test_payment_succeeded_event`);
});

test("acknowledges irrelevant signed Test-mode events without changing payment state", async () => {
  let reducerCalls = 0;
  const handler = createStripeTestWebhookHandler({
    env: environment(),
    fetcher: async () => { reducerCalls += 1; throw new Error("must not call"); },
  });
  const event = { ...paymentIntentEvent(), type: "payment_intent.processing" };
  const response = await handler(request(JSON.stringify(event)));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { received: true, ignored: true });
  assert.equal(reducerCalls, 0);
});

test("sends signed succeeded Test refunds and lost disputes only to the Test Wallet reducer", async () => {
  const calls = [];
  const responses = [[{ duplicate: false }], [{ duplicate: true }], [], null];
  const handler = createStripeTestWebhookHandler({
    env: environment(),
    fetcher: async (url, options) => {
      calls.push(JSON.parse(options.body));
      assert.equal(url, `${supabaseURL}/rest/v1/rpc/apply_verified_stripe_test_payment_adjustment_provider_event`);
      const result = responses.shift();
      return Response.json(result, { status: result === null ? 503 : 200 });
    },
  });
  const refund = paymentIntentEvent({
    id: "evt_testrefund", type: "refund.created",
    data: { object: { object: "refund", id: "re_test123", livemode: false,
      amount: 1900, currency: "usd", status: "succeeded", payment_intent: { id: "pi_test123" } } },
  });
  const dispute = paymentIntentEvent({
    id: "evt_testdispute", type: "charge.dispute.closed",
    data: { object: { object: "dispute", id: "dp_test123", livemode: false,
      amount: 13400, currency: "usd", status: "lost", payment_intent: "pi_test123" } },
  });

  const first = await handler(request(JSON.stringify(refund)));
  assert.deepEqual(await first.json(), { received: true, duplicate: false });
  const replay = await handler(request(JSON.stringify(refund)));
  assert.deepEqual(await replay.json(), { received: true, duplicate: true });
  const unrelated = await handler(request(JSON.stringify(dispute)));
  assert.deepEqual(await unrelated.json(), { received: true, ignored: true });
  const outOfOrder = await handler(request(JSON.stringify(dispute)));
  assert.equal(outOfOrder.status, 503);

  assert.deepEqual(calls[0], calls[1]);
  assert.deepEqual(calls[0], {
    p_provider_event_id: "evt_testrefund",
    p_event_type: "refund",
    p_occurred_at: new Date(refund.created * 1000).toISOString(),
    p_amount_minor: 1900,
    p_currency_code: "USD",
    p_payload_sha256: calls[0].p_payload_sha256,
    p_provider_object_id: "pi_test123",
    p_provider_adjustment_id: "re_test123",
  });
  assert.match(calls[0].p_payload_sha256, /^[a-f0-9]{64}$/);
  assert.equal(calls[2].p_event_type, "chargeback");
  assert.equal(calls[2].p_provider_adjustment_id, "dp_test123");
});

test("ignores pending Test adjustments and rejects Live adjustment objects", async () => {
  let calls = 0;
  const handler = createStripeTestWebhookHandler({
    env: environment(),
    fetcher: async () => { calls += 1; throw new Error("must not call"); },
  });
  const refund = { object: "refund", id: "re_pending123", livemode: false,
    amount: 1300, currency: "usd", status: "pending", payment_intent: "pi_test123" };
  const pending = paymentIntentEvent({ type: "refund.updated", data: { object: refund } });
  const ignored = await handler(request(JSON.stringify(pending)));
  assert.deepEqual(await ignored.json(), { received: true, ignored: true });
  const live = paymentIntentEvent({ type: "refund.updated",
    data: { object: { ...refund, livemode: true, status: "succeeded" } } });
  assert.equal((await handler(request(JSON.stringify(live)))).status, 400);
  assert.equal(calls, 0);
});

test("returns retryable failure if the reducer cannot confirm durable idempotent application", async () => {
  const handler = createStripeTestWebhookHandler({
    env: environment(),
    fetcher: async () => new Response("{}", { status: 503 }),
  });
  const response = await handler(request(JSON.stringify(paymentIntentEvent())));
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "payment_event_unavailable" });
});
