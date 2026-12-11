import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";
import { createStripeLivePaymentClearanceHandler } from "../../_shared/stripe-live-payment-clearance.mjs";

const backend = "https://hecmarjdbxnconcipnxp.supabase.co";
const stripe = "https://api.stripe.com";
const now = Date.parse("2026-12-03T12:00:00Z");
const cutoff = now / 1000;
const env = {
  COSIGN_STRIPE_LIVE_CLEARANCE_ENABLED: "true",
  COSIGN_STRIPE_LIVE_CLEARANCE_MODE: "live",
  COSIGN_STRIPE_LIVE_PARTIAL_REFUND_CLEARANCE_ENABLED: "true",
  COSIGN_BACKEND_ENV: "production",
  SUPABASE_URL: backend,
  SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_PartialRefundFixture" }),
  STRIPE_LIVE_CLEARANCE_WORKER_SECRET: "MockWorkerSecretIndependentOfStripe",
  STRIPE_LIVE_CLEARANCE_SECRET_KEY: "rk_live_MockRestrictedKey",
};
const row = {
  obligation_id: "10000000-1111-1111-1111-111111111111",
  quote_id: "10000000-1111-1111-1111-111111111112",
  payment_intent_id: "pi_FixturePartial",
  charge_id: "ch_FixturePartial",
  brand_total_minor: 12000,
  creator_amount_minor: 10000,
  refunded_gross_minor: 1000,
  currency_code: "USD",
};
const chargeBalance = {
  id: "txn_OriginalCharge", object: "balance_transaction", source: row.charge_id,
  type: "charge", amount: 12000, fee: 500, net: 11500, currency: "usd",
  status: "available", available_on: cutoff, exchange_rate: null,
};
const charge = {
  id: row.charge_id, object: "charge", payment_intent: row.payment_intent_id, livemode: true,
  currency: "usd", status: "succeeded", captured: true, paid: true, refunded: false, disputed: false,
  amount: 12000, amount_captured: 12000, amount_refunded: 1000, balance_transaction: chargeBalance,
  review: {
    id: "prv_ApprovedFixture", object: "review", livemode: true, open: false, closed_reason: "approved",
    charge: row.charge_id, payment_intent: row.payment_intent_id,
  },
};

function refund(suffix, amount, fee = 0, available = cutoff) {
  const id = "re_Fixture" + suffix;
  return {
    object: "refund", id, charge: row.charge_id, payment_intent: row.payment_intent_id, currency: "usd",
    amount, status: "succeeded",
    balance_transaction: {
      id: "txn_Refund" + suffix,
      object: "balance_transaction", source: id, type: "refund", reporting_category: "refund",
      balance_type: "payments", amount: -amount, fee, net: -amount - fee,
      currency: "usd", status: "available", available_on: available, exchange_rate: null,
    },
  };
}

const refunds = [refund("A", 700, -50, cutoff - 1), refund("B", 300)];
const normalClaim = "claim_stripe_live_payment_clearance";
const partialClaim = "claim_stripe_live_partial_refund_clearance";
const partialApply = "apply_verified_stripe_live_partial_refund_clearance";

function ordinaryRow(index) {
  return {
    ...row,
    obligation_id: `20000000-1111-1111-1111-11111111111${index}`,
    quote_id: `30000000-1111-1111-1111-11111111111${index}`,
    payment_intent_id: "pi_Ordinary" + index, charge_id: "ch_Ordinary" + index,
  };
}

function fixture({
  configuration, ordinary = [], partial = [row], original = charge, refundRows = refunds,
  listProperties = {}, stripeListStatus = 200, partialClaimStatus = 200, receipt, clock = () => now,
} = {}) {
  const calls = [];
  const chargeBody = JSON.stringify(original, null, 1);
  const listBody = JSON.stringify({ object: "list", has_more: false, data: refundRows, ...listProperties }, null, 2);
  const handler = createStripeLivePaymentClearanceHandler({
    env: { ...env, ...configuration },
    now: clock,
    fetcher: async (address, init) => {
      const url = new URL(address);
      const rpc = url.origin === backend ? url.pathname.split("/").at(-1) : null;
      calls.push({ url, rpc, ...init });
      if (rpc === normalClaim) return Response.json(ordinary);
      if (rpc === partialClaim) return Response.json(partial, { status: partialClaimStatus });
      if (rpc?.startsWith("apply_verified")) {
        const quote = JSON.parse(init.body).p_quote_id;
        const expected = [...ordinary, ...partial].find((candidate) => candidate.quote_id === quote);
        return Response.json(receipt ?? [{
          obligation_id: expected?.obligation_id, funding_status: "cleared", payment_version: 4, duplicate: false,
        }]);
      }
      assert.equal(url.origin, stripe);
      assert.equal(init.method, "GET");
      if (url.pathname === "/v1/refunds") return new Response(listBody, { status: stripeListStatus });
      if (url.pathname === `/v1/charges/${row.charge_id}`) return new Response(chargeBody);
      const normal = ordinary.find((candidate) => url.pathname === `/v1/charges/${candidate.charge_id}`);
      assert.ok(normal);
      return Response.json({
        ...charge, id: normal.charge_id, payment_intent: normal.payment_intent_id, amount_refunded: 0, review: null,
        balance_transaction: { ...chargeBalance, source: normal.charge_id },
      });
    },
  });
  return {
    calls, chargeBody, listBody,
    run({ token = env.STRIPE_LIVE_CLEARANCE_WORKER_SECRET, method = "POST", headers = {} } = {}) {
      return handler(new Request(backend + "/functions/v1/stripe-live-payment-clearance", {
        method, headers: { Authorization: `Bearer ${token}`, ...headers },
      }));
    },
  };
}

function didApply(calls) {
  return calls.some(({ rpc }) => rpc === partialApply);
}

test("partial refund path stays default-off and shares the existing independently authenticated Live gates", async () => {
  const off = fixture({ configuration: { COSIGN_STRIPE_LIVE_PARTIAL_REFUND_CLEARANCE_ENABLED: undefined } });
  assert.deepEqual(await (await off.run()).json(), { claimed: 0, cleared: 0, deferred: 0, failed: 0 });
  assert.deepEqual(off.calls.map(({ rpc, body }) => [rpc, JSON.parse(body)]), [[normalClaim, { p_limit: 5 }]]);
  const invalidAuth = fixture();
  assert.equal((await invalidAuth.run({ token: "wrong token" })).status, 401);
  assert.equal((await invalidAuth.run({ method: "GET" })).status, 405);
  assert.equal((await invalidAuth.run({ headers: { Origin: "https://example.invalid" } })).status, 403);
  assert.equal(invalidAuth.calls.length, 0);

  for (const configuration of [
    { COSIGN_STRIPE_LIVE_CLEARANCE_ENABLED: "false" },
    { COSIGN_STRIPE_LIVE_CLEARANCE_MODE: "test" },
    { COSIGN_BACKEND_ENV: "staging" },
    { SUPABASE_URL: backend + ".example.invalid" },
    { STRIPE_LIVE_CLEARANCE_SECRET_KEY: "rk_test_NotLive" },
  ]) {
    const denied = fixture({ configuration });
    assert.equal((await denied.run()).status, 503);
    assert.equal(denied.calls.length, 0);
  }
});

test("applies exact available card refund proof and hashes both verbatim responses", async () => {
  const { calls, run, chargeBody, listBody } = fixture();
  const response = await run();
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { claimed: 1, cleared: 1, deferred: 0, failed: 0 });
  assert.equal(calls.length, 5);
  assert.deepEqual(calls.slice(0, 2).map(({ rpc, body }) => [rpc, JSON.parse(body)]), [
    [normalClaim, { p_limit: 4 }],
    [partialClaim, { p_limit: 5 }],
  ]);
  const [,, chargeRead, refundRead, apply] = calls;
  assert.equal(chargeRead.url.href.split("?")[0], stripe + "/v1/charges/" + row.charge_id);
  assert.deepEqual(chargeRead.url.searchParams.getAll("expand[]"), ["balance_transaction", "review"]);
  assert.equal(refundRead.url.origin + refundRead.url.pathname, stripe + "/v1/refunds");
  assert.deepEqual([...refundRead.url.searchParams.entries()], [
    ["charge", row.charge_id], ["limit", "25"], ["expand[]", "data.balance_transaction"],
  ]);
  for (const read of [chargeRead, refundRead]) {
    assert.equal(read.method, "GET");
    assert.equal(read.redirect, "error");
    assert.deepEqual(read.headers, { Authorization: "Bearer " + env.STRIPE_LIVE_CLEARANCE_SECRET_KEY });
  }
  assert.equal(apply.rpc, partialApply);
  assert.equal(apply.headers.apikey, "sb_secret_PartialRefundFixture");
  const hash = createHash("sha256").update(JSON.stringify([chargeBody, listBody])).digest("hex");
  assert.deepEqual(JSON.parse(apply.body), {
    p_quote_id: row.quote_id,
    p_charge_id: row.charge_id,
    p_balance_transaction_id: chargeBalance.id,
    p_gross_minor: 12000,
    p_fee_minor: 500,
    p_net_minor: 11500,
    p_currency_code: "USD",
    p_available_at: new Date(now).toISOString(),
    p_checked_at: new Date(now).toISOString(),
    p_refunds: [
      { refund_id: "re_FixtureA", balance_transaction_id: "txn_RefundA", gross_minor: 700,
        net_debit_minor: 650, available_at: new Date(now - 1000).toISOString() },
      { refund_id: "re_FixtureB", balance_transaction_id: "txn_RefundB", gross_minor: 300,
        net_debit_minor: 300, available_at: new Date(now).toISOString() },
    ],
    p_payload_sha256: hash,
  });
});

test("keeps ordinary and partial candidates within five slots even when ordinary clearance is busy", async () => {
  const ordinary = [0, 1, 2, 3].map(ordinaryRow);
  const { calls, run } = fixture({ ordinary });
  assert.deepEqual(await (await run()).json(), { claimed: 5, cleared: 5, deferred: 0, failed: 0 });
  assert.deepEqual(calls.slice(0, 2).map(({ rpc, body }) => [rpc, JSON.parse(body)]), [
    [normalClaim, { p_limit: 4 }], [partialClaim, { p_limit: 1 }],
  ]);
  assert.equal(calls.filter(({ rpc }) => rpc === "apply_verified_stripe_live_payment_clearance").length, 4);
});

test("records a check timestamp after both observations and refuses a backward-moving clock", async () => {
  const first = refunds[0];
  const refundRows = [
    { ...first, balance_transaction: { ...first.balance_transaction, available_on: cutoff + 1 } },
    refunds[1],
  ];
  const times = [now, now + 1000];
  const worker = fixture({ refundRows, clock: () => times.shift() });
  assert.equal((await worker.run()).status, 200);
  assert.equal(JSON.parse(worker.calls.at(-1).body).p_checked_at, new Date(now + 1000).toISOString());

  const backwards = [now, now - 1000];
  const stalled = fixture({ clock: () => backwards.shift() });
  assert.equal((await stalled.run()).status, 503);
  assert.ok(!didApply(stalled.calls));
});

test("deferred or mismatched charge states do not trigger refund reads or apply", async () => {
  for (const original of [
    { ...charge, amount_refunded: 0 }, { ...charge, amount_refunded: 1001 }, { ...charge, refunded: true },
    { ...charge, disputed: true }, { ...charge, amount_captured: 11999 },
    { ...charge, review: { ...charge.review, open: true, closed_reason: null } },
    { ...charge, balance_transaction: { ...chargeBalance, status: "pending" } },
  ]) {
    const { calls, run } = fixture({ original });
    assert.deepEqual(await (await run()).json(), { claimed: 1, cleared: 0, deferred: 1, failed: 0 });
    assert.equal(calls.length, 3);
  }
  for (const original of [
    { ...charge, livemode: false }, { ...charge, transfer_data: { destination: "acct_Other" } },
    { ...charge, application_fee_amount: 0 }, { ...charge, on_behalf_of: "acct_Other" },
    { ...charge, review: "prv_Unexpanded" }, { ...charge, review: { ...charge.review, charge: "ch_Wrong" } },
  ]) {
    const { calls, run } = fixture({ original });
    assert.equal((await run()).status, 503);
    assert.equal(calls.length, 3);
  }
});

test("holds pending, unavailable, or insufficient refund balance evidence", async () => {
  const first = refunds[0];
  for (const refundRows of [
    [],
    [first],
    [{ ...first, status: "pending" }, refunds[1]],
    [{ ...first, status: "failed" }, refunds[1]],
    [{ ...first, balance_transaction: null }, refunds[1]],
    [{ ...first, balance_transaction: { ...first.balance_transaction, status: "pending" } }, refunds[1]],
    [{ ...first, balance_transaction: { ...first.balance_transaction, available_on: cutoff + 1 } }, refunds[1]],
    [refund("A", 700, 11000), refunds[1]],
  ]) {
    const { calls, run } = fixture({ refundRows });
    assert.deepEqual(await (await run()).json(), { claimed: 1, cleared: 0, deferred: 1, failed: 0 });
    assert.ok(!didApply(calls));
  }
});

test("rejects truncated, ambiguous, malformed, or FX refund evidence", async () => {
  const first = refunds[0];
  for (const overrides of [
    { listProperties: { has_more: true } },
    { listProperties: { has_more: undefined } },
    { listProperties: { object: "refund" } },
    { stripeListStatus: 429 },
    { refundRows: Array(26).fill(first) },
    { refundRows: [first, first] },
    { refundRows: [first, { ...refunds[1], balance_transaction: { ...refunds[1].balance_transaction, id: first.balance_transaction.id } }] },
    { refundRows: [{ ...first, balance_transaction: "txn_Unexpanded" }, refunds[1]] },
    ...[
      { charge: "ch_Wrong" }, { payment_intent: "pi_Wrong" }, { payment_intent: null },
      { currency: "eur" }, { livemode: false }, { transfer_reversal: "trr_External" },
    ].map((patch) => ({ refundRows: [{ ...first, ...patch }, refunds[1]] })),
    ...[
      { source: "re_Other" }, { amount: 700 }, { amount: -699 }, { net: 1 }, { net: -699 },
      { type: "payment_refund" }, { reporting_category: "partial_capture_reversal" },
      { currency: "eur" }, { exchange_rate: 1 }, { balance_type: "issuing" }, { fee: -800, net: 100 },
      { status: "unknown" }, { id: chargeBalance.id }, { available_on: -1 },
    ].map((patch) => ({ refundRows: [{ ...first, balance_transaction: { ...first.balance_transaction, ...patch } }, refunds[1]] })),
  ]) {
    const { calls, run } = fixture(overrides);
    const response = await run();
    assert.equal(response.status, 503, JSON.stringify(overrides));
    assert.deepEqual(await response.json(), { claimed: 1, cleared: 0, deferred: 0, failed: 1 });
    assert.ok(!didApply(calls));
  }
});

test("blocks invalid partial claim amounts and treats missing database acknowledgment as retryable", async () => {
  for (const refunded_gross_minor of [undefined, 0, -1, 12000, 12001, "1000", 0.5]) {
    const { calls, run } = fixture({ partial: [{ ...row, refunded_gross_minor }] });
    assert.equal((await run()).status, 503);
    assert.equal(calls.length, 2);
  }
  const unavailable = fixture({ partialClaimStatus: 503 });
  assert.equal((await unavailable.run()).status, 503);
  assert.equal(unavailable.calls.length, 2);
  const ordinaryStillClears = fixture({ ordinary: [ordinaryRow(0)], partialClaimStatus: 503 });
  const ordinaryResponse = await ordinaryStillClears.run();
  assert.equal(ordinaryResponse.status, 503);
  assert.deepEqual(await ordinaryResponse.json(), { claimed: 1, cleared: 1, deferred: 0, failed: 0 });
  const duplicate = fixture({ ordinary: [ordinaryRow(0)], partial: [ordinaryRow(0)] });
  assert.equal((await duplicate.run()).status, 503);
  assert.ok(!didApply(duplicate.calls));
  const noReceipt = fixture({ receipt: [{ obligation_id: row.obligation_id, funding_status: "received" }] });
  const response = await noReceipt.run();
  assert.equal(response.status, 503);
  assert.equal(await response.json().then(({ failed }) => failed), 1);
});
