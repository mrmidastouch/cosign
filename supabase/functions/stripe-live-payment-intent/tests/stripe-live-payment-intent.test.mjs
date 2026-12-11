import assert from "node:assert/strict";
import test from "node:test";
import { createStripeLivePaymentIntentHandler } from "../../_shared/stripe-payment-intent.mjs";

const backend = "https://hecmarjdbxnconcipnxp.supabase.co";
const stripe = "https://api.stripe.com/v1/payment_intents";
const clock = Date.parse("2026-12-03T18:00:00.000Z");
const obligationID = "a8c8b6b0-c4f3-4a16-8b4a-a22d26d3b4be";
const quoteID = "04a8cd0e-6de5-4f8c-bdad-f3e9fb18b802";
const intentID = "pi_unitFixture1";
const amount = {
  amount_minor: 10000,
  currency_code: "USD",
  cosign_fee_minor: 50,
  stripe_processing_fee_minor: 332,
  brand_total_minor: 10382,
  fee_schedule_reference: "local-live-fixture",
};
const bound = {
  ...amount,
  obligation_id: obligationID,
  quote_id: quoteID,
  payment_intent_id: intentID,
  payment_intent_status: "requires_payment_method",
};
const quote = {
  ...bound,
  created_at: new Date(clock).toISOString(),
  contract_version: 4,
  idempotency_key: `cosign_live_pi_${quoteID}`,
};
const intent = {
  object: "payment_intent",
  id: intentID,
  status: "requires_payment_method",
  livemode: true,
  amount: amount.brand_total_minor,
  currency: "usd",
  client_secret: `${intentID}_secret_unitFixture`,
  metadata: {
    cosign_obligation_id: obligationID,
    cosign_contract_version: "4",
    cosign_payment_quote_id: quoteID,
  },
};
const settings = {
  COSIGN_STRIPE_LIVE_PAYMENT_INTENT_ENABLED: "true",
  COSIGN_STRIPE_LIVE_PAYMENT_INTENT_MODE: "live",
  COSIGN_STRIPE_LIVE_WEBHOOK_ENABLED: "true",
  COSIGN_STRIPE_LIVE_WEBHOOK_MODE: "live",
  COSIGN_BACKEND_ENV: "production",
  SUPABASE_URL: backend,
  SUPABASE_ANON_KEY: "sb_publishable_unit_fixture",
  SUPABASE_SERVICE_ROLE_KEY: "sb_secret_unit_fixture",
  STRIPE_LIVE_SECRET_KEY: "rk_live_unit_fixture_123456",
  STRIPE_LIVE_PUBLISHABLE_KEY: "pk_live_unitfixture",
  STRIPE_LIVE_WEBHOOK_SECRET: "whsec_local_live_capture_fixture_only",
};
const collect = {
  action: "collect",
  expected_quote_id: quoteID,
  expected_payment_intent_id: intentID,
};

function fixture({ env, reservation = quote, provider = intent, quoteFailure, binding = bound } = {}) {
  const requests = [];
  const handle = createStripeLivePaymentIntentHandler({
    env: { ...settings, ...env },
    now: () => clock,
    fetcher: async (url, options) => {
      requests.push({ url, ...options });
      if (url === `${backend}/auth/v1/user`) return Response.json({ id: quoteID });
      if (url === `${backend}/rest/v1/rpc/quote_my_stripe_live_payment_intent`) {
        return quoteFailure
          ? Response.json({ message: quoteFailure }, { status: 400 }) : Response.json([reservation]);
      }
      if (url === `${backend}/rest/v1/rpc/bind_stripe_live_payment_intent_fee_quote`) {
        return Response.json([binding]);
      }
      if (url === stripe || url === `${stripe}/${intentID}`) return Response.json(provider);
      throw new Error("unexpected network request");
    },
  });
  function send(input = {}) {
    return handle(new Request(`${backend}/functions/v1/stripe-live-payment-intent`, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: "Bearer fixture-session" },
      body: JSON.stringify({ obligation_id: obligationID, ...input }),
    }));
  }
  return { send, requests };
}

test("live checkout fails closed with disabled, mismatched, or Test configuration", async () => {
  for (const env of [
    { COSIGN_STRIPE_LIVE_PAYMENT_INTENT_ENABLED: undefined },
    { COSIGN_STRIPE_LIVE_PAYMENT_INTENT_MODE: "test" },
    { SUPABASE_URL: "https://uezrfdruqotvwzlzglqi.supabase.co" },
    { COSIGN_BACKEND_ENV: "staging" },
  ]) {
    const { send, requests } = fixture({ env });
    assert.equal((await send()).status, 404);
    assert.equal(requests.length, 0);
  }
  const wrongKey = fixture({ env: { STRIPE_LIVE_SECRET_KEY: "rk_test_unit_fixture_123456" } });
  assert.equal((await wrongKey.send()).status, 503);
  assert.equal(wrongKey.requests.length, 0);
});

test("prepare uses the immutable quote, creates an unconfirmed intent, and binds only live evidence", async () => {
  const { send, requests } = fixture({
    reservation: { ...quote, payment_intent_id: null, payment_intent_status: null },
  });
  const response = await send();
  const body = await response.json();
  assert.equal(response.status, 201);
  assert.equal(body.mode, "live");
  assert.equal(body.quote_id, quoteID);
  assert.equal(body.client_secret, undefined);
  assert.equal(body.brand_total_minor, amount.brand_total_minor);
  assert.equal(requests.length, 4);
  const [, readQuote, create, bind] = requests;
  assert.deepEqual(JSON.parse(readQuote.body), { p_obligation_id: obligationID });
  assert.equal(create.url, stripe);
  assert.equal(create.redirect, "error");
  assert.equal(create.headers["Idempotency-Key"], quote.idempotency_key);
  const form = new URLSearchParams(create.body);
  assert.equal(form.get("amount"), String(amount.brand_total_minor));
  assert.equal(form.get("metadata[cosign_payment_quote_id]"), quoteID);
  for (const key of ["confirm", "payment_method", "transfer_data[destination]", "application_fee_amount"]) {
    assert.equal(form.has(key), false);
  }
  assert.equal(bind.headers.apikey, settings.SUPABASE_SERVICE_ROLE_KEY);
  assert.equal(bind.headers.Authorization, undefined);
  assert.equal(JSON.parse(bind.body).p_livemode, true);
});

test("provider evidence with Test mode or the wrong amount or quote cannot bind", async () => {
  for (const provider of [
    { ...intent, livemode: false },
    { ...intent, amount: 10000 },
    { ...intent, metadata: { ...intent.metadata, cosign_payment_quote_id: obligationID } },
  ]) {
    const { send, requests } = fixture({
      provider, reservation: { ...quote, payment_intent_id: null, payment_intent_status: null },
    });
    assert.equal((await send()).status, 503);
    assert.equal(requests.length, 3);
  }
});

test("collection requires a configured live webhook, collection flag, and reviewed binding", async () => {
  const disabled = fixture();
  assert.equal((await disabled.send(collect)).status, 404);
  assert.equal(disabled.requests.length, 0);
  const wrongKey = fixture({ env: {
    COSIGN_STRIPE_LIVE_PAYMENT_COLLECTION_ENABLED: "true", STRIPE_LIVE_PUBLISHABLE_KEY: "pk_test_unitfixture",
  } });
  assert.equal((await wrongKey.send(collect)).status, 503);
  assert.equal(wrongKey.requests.length, 0);

  const env = { COSIGN_STRIPE_LIVE_PAYMENT_COLLECTION_ENABLED: "true" };
  const noWebhook = fixture({ env: { ...env, COSIGN_STRIPE_LIVE_WEBHOOK_ENABLED: "false" } });
  assert.equal((await noWebhook.send(collect)).status, 404);
  assert.equal(noWebhook.requests.length, 0);
  const disabledAdapter = fixture({ env, quoteFailure: "stripe_live_payment_capture_not_configured" });
  assert.equal((await disabledAdapter.send(collect)).status, 503);
  assert.equal(disabledAdapter.requests.length, 2);

  const { send, requests } = fixture({ env });
  assert.equal((await send({ action: "collect" })).status, 400);
  assert.equal(requests.length, 0);
  assert.equal((await send({ ...collect, expected_payment_intent_id: "pi_alternate" })).status, 409);
  assert.equal(requests.length, 2);
  requests.length = 0;
  const response = await send(collect);
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.client_secret, intent.client_secret);
  assert.equal(body.publishable_key, settings.STRIPE_LIVE_PUBLISHABLE_KEY);
  assert.deepEqual(JSON.parse(requests[1].body), {
    p_obligation_id: obligationID, p_expected_quote_id: quoteID, p_expected_payment_intent_id: intentID,
  });
  assert.equal(requests[2].url, `${stripe}/${intentID}`);
  assert.equal(requests[2].method, "GET");
  assert.equal(requests.length, 3);

  const stale = fixture({ env, quoteFailure: "stripe_live_payment_review_changed" });
  assert.equal((await stale.send(collect)).status, 409);
  assert.equal(stale.requests.length, 2);
});
