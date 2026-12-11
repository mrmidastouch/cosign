import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";
import { createStripeLivePaymentClearanceHandler } from "../../_shared/stripe-live-payment-clearance.mjs";

const baseURL = "https://hecmarjdbxnconcipnxp.supabase.co";
const env = {
  COSIGN_STRIPE_LIVE_CLEARANCE_ENABLED: "true",
  COSIGN_STRIPE_LIVE_CLEARANCE_MODE: "live",
  COSIGN_BACKEND_ENV: "production",
  SUPABASE_URL: baseURL,
  SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_MockServiceKey" }),
  STRIPE_LIVE_CLEARANCE_WORKER_SECRET: "MockWorkerSecretIndependentOfStripe",
  STRIPE_LIVE_CLEARANCE_SECRET_KEY: "rk_live_MockRestrictedKey",
};
const now = Date.parse("2026-12-03T12:00:00Z");
const candidate = {
  obligation_id: "12345678-1234-1234-1234-123456789abc",
  quote_id: "abcdef12-1234-1234-1234-123456789abc",
  payment_intent_id: "pi_MockIntent",
  charge_id: "ch_MockCharge",
  brand_total_minor: 12000,
  creator_amount_minor: 10000,
  currency_code: "USD",
};
const balanceTransaction = {
  object: "balance_transaction",
  id: "txn_MockTransaction",
  source: candidate.charge_id,
  type: "charge",
  currency: "usd",
  amount: 12000,
  fee: 500,
  net: 11500,
  exchange_rate: null,
  available_on: now / 1000,
  status: "available",
};
const charge = {
  object: "charge",
  livemode: true,
  id: candidate.charge_id,
  payment_intent: candidate.payment_intent_id,
  status: "succeeded",
  paid: true,
  captured: true,
  amount: 12000,
  amount_captured: 12000,
  amount_refunded: 0,
  refunded: false,
  disputed: false,
  currency: "usd",
  balance_transaction: balanceTransaction,
};
const approvedReview = {
  object: "review",
  id: "prv_MockReview",
  livemode: true,
  charge: candidate.charge_id,
  payment_intent: candidate.payment_intent_id,
  open: false,
  closed_reason: "approved",
};
const receipt = [{
  obligation_id: candidate.obligation_id,
  funding_status: "cleared",
  payment_version: 3,
  duplicate: false,
}];
const claimPath = "/rest/v1/rpc/claim_stripe_live_payment_clearance";
const applyPath = "/rest/v1/rpc/apply_verified_stripe_live_payment_clearance";

function scenario({
  overrides = {}, claims = [candidate], chargeResponse = charge,
  applyResponse = receipt, stripeStatus = 200,
} = {}) {
  const calls = [];
  const payload = JSON.stringify(chargeResponse);
  const handler = createStripeLivePaymentClearanceHandler({
    env: { ...env, ...overrides },
    now: () => now,
    fetcher: async (url, init) => {
      const parsed = new URL(url);
      calls.push({ parsed, init });
      if (parsed.pathname === claimPath) return Response.json(claims);
      if (parsed.pathname === applyPath) return Response.json(applyResponse);
      if (parsed.pathname === "/v1/charges/ch_Unavailable") return new Response(null, { status: 503 });
      return new Response(payload, { status: stripeStatus });
    },
  });
  return {
    calls, payload,
    invoke({ method = "POST", token = env.STRIPE_LIVE_CLEARANCE_WORKER_SECRET, headers = {} } = {}) {
      return handler(new Request("https://example.invalid/clearance", {
        method,
        headers: { Authorization: `Bearer ${token}`, ...headers },
      }));
    },
  };
}

test("only the dedicated valid worker secret may claim a batch", async () => {
  const worker = scenario();
  assert.equal((await worker.invoke({ method: "GET" })).status, 405);
  assert.equal((await worker.invoke({ headers: { Origin: "https://example.invalid" } })).status, 403);
  assert.equal((await worker.invoke({ token: "wrong" })).status, 401);
  assert.equal((await worker.invoke({ token: env.STRIPE_LIVE_CLEARANCE_SECRET_KEY })).status, 401);
  assert.equal((await worker.invoke({ token: "sb_secret_MockServiceKey" })).status, 401);
  assert.equal(worker.calls.length, 0);
});

test("configuration is default-off and pinned to Production with a restricted live key", async () => {
  for (const overrides of [
    { COSIGN_STRIPE_LIVE_CLEARANCE_ENABLED: undefined },
    { COSIGN_STRIPE_LIVE_CLEARANCE_MODE: "test" },
    { COSIGN_BACKEND_ENV: "staging" },
    { SUPABASE_URL: "https://uezrfdruqotvwzlzglqi.supabase.co" },
    { SUPABASE_URL: `${baseURL}/rest` },
    { SUPABASE_URL: `${baseURL}.example.invalid` },
    { SUPABASE_URL: `${baseURL}:8443` },
    { STRIPE_LIVE_CLEARANCE_SECRET_KEY: "sk_live_NotRestricted" },
    { STRIPE_LIVE_CLEARANCE_SECRET_KEY: "rk_test_NotLive" },
    { STRIPE_LIVE_CLEARANCE_SECRET_KEY: undefined, STRIPE_SECRET_KEY: "rk_live_NotTheDedicatedKey" },
    { SUPABASE_SECRET_KEYS: undefined, SUPABASE_ANON_KEY: "anon" },
  ]) {
    const worker = scenario({ overrides });
    assert.equal((await worker.invoke()).status, 503);
    assert.equal(worker.calls.length, 0);
  }
});

test("reads only the exact Stripe charge and applies verified evidence to the exact quote", async () => {
  const worker = scenario();
  const response = await worker.invoke();
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { claimed: 1, cleared: 1, deferred: 0, failed: 0 });
  const [claimCall, stripeCall, applyCall] = worker.calls;
  assert.equal(worker.calls.length, 3);
  assert.equal(claimCall.parsed.href, baseURL + claimPath);
  assert.equal(claimCall.init.method, "POST");
  assert.deepEqual(JSON.parse(claimCall.init.body), { p_limit: 5 });
  assert.equal(claimCall.init.headers.apikey, "sb_secret_MockServiceKey");
  assert.equal(stripeCall.parsed.origin, "https://api.stripe.com");
  assert.equal(stripeCall.parsed.pathname, "/v1/charges/ch_MockCharge");
  assert.deepEqual([...stripeCall.parsed.searchParams], [
    ["expand[]", "balance_transaction"],
    ["expand[]", "review"],
  ]);
  assert.equal(stripeCall.init.method, "GET");
  assert.equal(stripeCall.init.redirect, "error");
  assert.equal(stripeCall.init.body, undefined);
  assert.deepEqual(stripeCall.init.headers, { Authorization: "Bearer rk_live_MockRestrictedKey" });
  assert.equal(applyCall.parsed.href, baseURL + applyPath);
  assert.equal(applyCall.init.headers.apikey, "sb_secret_MockServiceKey");
  assert.equal(applyCall.init.method, "POST");
  assert.deepEqual(JSON.parse(applyCall.init.body), {
    p_quote_id: candidate.quote_id,
    p_charge_id: candidate.charge_id,
    p_balance_transaction_id: "txn_MockTransaction",
    p_gross_minor: 12000,
    p_fee_minor: 500,
    p_net_minor: 11500,
    p_currency_code: "USD",
    p_available_at: new Date(now).toISOString(),
    p_checked_at: new Date(now).toISOString(),
    p_payload_sha256: createHash("sha256").update(worker.payload).digest("hex"),
  });
});

test("defers pending, held, refunded, disputed, uncaptured, and insufficient-net charges", async () => {
  for (const change of [
    { balance_transaction: null },
    { balance_transaction: undefined },
    { status: "pending" },
    { review: { ...approvedReview, open: true, closed_reason: null } },
    { review: { ...approvedReview, closed_reason: "acknowledged" } },
    { refunded: true, amount_refunded: 12000 },
    { refunded: false, amount_refunded: 50 },
    { disputed: true },
    { captured: false, amount_captured: 0 },
    { amount_captured: 11999 },
    { balance_transaction: { ...balanceTransaction, status: "pending" } },
    { balance_transaction: { ...balanceTransaction, available_on: now / 1000 + 1 } },
    { balance_transaction: { ...balanceTransaction, fee: 2001, net: 9999 } },
  ]) {
    const worker = scenario({ chargeResponse: { ...charge, ...change } });
    const response = await worker.invoke();
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { claimed: 1, cleared: 0, deferred: 1, failed: 0 });
    assert.equal(worker.calls.length, 2);
  }
});

test("rejects mismatched, malformed, or converted Stripe evidence before applying", async () => {
  for (const change of [
    { livemode: false },
    { object: "payment_intent" },
    { id: "ch_WrongCharge" },
    { payment_intent: "pi_WrongIntent" },
    { amount: 12001 },
    { currency: "eur" },
    { transfer_data: { destination: "acct_Other" } },
    { application_fee_amount: 0 },
    { on_behalf_of: "acct_Other" },
    { source_transfer: "tr_Source" },
    { transfer: "tr_Destination" },
    { destination: "acct_Destination" },
    { balance_transaction: "txn_NotExpanded" },
    ...[
      { id: "notatransaction" }, { source: "ch_WrongSource" }, { type: "transfer" },
      { balance_type: "issuing" }, { type: "payment" }, { amount: 11999 }, { fee: -1 },
      { net: 11501 }, { exchange_rate: 1 }, { currency: "eur" }, { available_on: -1 },
    ].map((fields) => ({ balance_transaction: { ...balanceTransaction, ...fields } })),
  ]) {
    const worker = scenario({ chargeResponse: { ...charge, ...change } });
    const response = await worker.invoke();
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { claimed: 1, cleared: 0, deferred: 0, failed: 1 });
    assert.equal(worker.calls.length, 2);
  }
});

test("fails malformed batches closed before any Stripe reads", async () => {
  for (const claims of [
    null, [candidate, candidate], Array(6).fill(candidate),
    [{ ...candidate, charge_id: "ch_Mock/redirect" }],
    [{ ...candidate, brand_total_minor: "12000" }],
    [{ ...candidate, brand_total_minor: 100_000_000 }],
    [{ ...candidate, creator_amount_minor: 12001 }],
  ]) {
    const worker = scenario({ claims });
    assert.equal((await worker.invoke()).status, 503);
    assert.equal(worker.calls.length, 1);
  }
  const empty = scenario({ claims: [] });
  assert.deepEqual(await (await empty.invoke()).json(), { claimed: 0, cleared: 0, deferred: 0, failed: 0 });
  assert.equal(empty.calls.length, 1);
});

test("accepts the matching duplicate receipt and rejects unavailable or unrelated receipts", async () => {
  const duplicate = scenario({ applyResponse: [{ ...receipt[0], duplicate: true }] });
  assert.equal((await duplicate.invoke()).status, 200);
  const wrongReceipt = scenario({ applyResponse: [{ ...receipt[0], funding_status: "received" }] });
  assert.equal((await wrongReceipt.invoke()).status, 503);
  const wrongObligation = scenario({ applyResponse: [{ ...receipt[0], obligation_id: candidate.quote_id }] });
  assert.equal((await wrongObligation.invoke()).status, 503);
  const providerFailure = scenario({ stripeStatus: 429 });
  assert.equal((await providerFailure.invoke()).status, 503);
  assert.equal(providerFailure.calls.length, 2);
});

test("an available Payments balance at the checked timestamp can clear", async () => {
  const explicitPaymentsBalance = scenario({
    chargeResponse: { ...charge, balance_transaction: { ...balanceTransaction, balance_type: "payments" } },
  });
  assert.equal((await explicitPaymentsBalance.invoke()).status, 200);
});

test("an approved live Radar review can clear with an exact charge or PaymentIntent reference", async () => {
  for (const review of [
    approvedReview,
    { ...approvedReview, payment_intent: null },
    { ...approvedReview, charge: null },
  ]) {
    const worker = scenario({ chargeResponse: { ...charge, review } });
    const response = await worker.invoke();
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { claimed: 1, cleared: 1, deferred: 0, failed: 0 });
    assert.equal(worker.calls[2].parsed.pathname, applyPath);
  }
});

test("an unexpanded, malformed, Test-mode, or unrelated Radar review cannot clear", async () => {
  for (const review of [
    "prv_Unexpanded",
    ...[
      { object: "charge" }, { id: "not_a_review" }, { livemode: false }, { open: undefined },
      { closed_reason: null }, { open: true, closed_reason: "approved" },
      { charge: "ch_WrongCharge" }, { payment_intent: "pi_WrongIntent" },
      { charge: null, payment_intent: null },
    ].map((fields) => ({ ...approvedReview, ...fields })),
  ]) {
    const worker = scenario({ chargeResponse: { ...charge, review } });
    const response = await worker.invoke();
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { claimed: 1, cleared: 0, deferred: 0, failed: 1 });
    assert.equal(worker.calls.length, 2);
  }
});

test("an unavailable charge does not prevent a different claimed quote from clearing", async () => {
  const unavailable = {
    ...candidate,
    obligation_id: "22345678-1234-1234-1234-123456789abc",
    quote_id: "bbcdef12-1234-1234-1234-123456789abc",
    payment_intent_id: "pi_Unavailable",
    charge_id: "ch_Unavailable",
  };
  const worker = scenario({ claims: [unavailable, candidate] });
  const response = await worker.invoke();
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { claimed: 2, cleared: 1, deferred: 0, failed: 1 });
  const applies = worker.calls.filter(({ parsed }) => parsed.pathname === applyPath);
  assert.deepEqual(applies.map(({ init }) => JSON.parse(init.body).p_quote_id), [candidate.quote_id]);
});
