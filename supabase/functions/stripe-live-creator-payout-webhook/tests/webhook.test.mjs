import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import test from "node:test";
import { createStripeLiveCreatorPayoutWebhookHandler } from "../../_shared/stripe-live-creator-payout-webhook.mjs";

const backend = "https://hecmarjdbxnconcipnxp.supabase.co";
const secret = "whsec_fixture_connected_payout_signing";
const clock = Date.parse("2026-12-03T12:00:00Z");
const stamp = clock / 1000;
const withdrawalID = "a8c8b6b0-c4f3-4a16-8b4a-a22d26d3b4be";
const settings = {
  SUPABASE_URL: backend, SUPABASE_SERVICE_ROLE_KEY: "sb_secret_fixture", COSIGN_BACKEND_ENV: "production",
  COSIGN_STRIPE_LIVE_PAYOUT_MODE: "live", COSIGN_STRIPE_LIVE_PAYOUT_WEBHOOK_ENABLED: "true",
  STRIPE_LIVE_CONNECT_PAYOUT_WEBHOOK_SECRET: secret,
};

function event({ payout, ...overrides } = {}) {
  return {
    id: "evt_ConnectedPayout", object: "event", type: "payout.paid", livemode: true,
    created: stamp - 30, account: "acct_ConnectedFixture",
    data: { object: {
      id: "po_Fixture", object: "payout", livemode: true, status: "paid", amount: 9760, currency: "usd",
      automatic: false, method: "standard",
      metadata: { cosign_withdrawal_id: withdrawalID, cosign_provider_mode: "live" },
      ...payout,
    } },
    ...overrides,
  };
}

function signature(payload, time = stamp, signingSecret = secret) {
  const digest = createHmac("sha256", signingSecret).update(`${time}.${payload}`).digest("hex");
  return `t=${time},v1=${digest}`;
}

function fixture({ env, reduce, method = "POST" } = {}) {
  const calls = [];
  const handler = createStripeLiveCreatorPayoutWebhookHandler({
    env: { ...settings, ...env }, now: () => clock,
    fetcher: async (url, init) => {
      calls.push({ url, ...init });
      return reduce ? reduce(calls.length) : Response.json({ accepted: true, duplicate: false });
    },
  });
  function send(payload = JSON.stringify(event()), headers = {}) {
    return handler(new Request(backend + "/functions/v1/stripe-live-creator-payout-webhook", {
      method, body: method === "POST" ? payload : undefined,
      headers: { "stripe-signature": signature(payload), ...headers },
    }));
  }
  return { calls, send, handler };
}

test("webhook uses an independent default-off Live configuration and authenticates the raw payload", async () => {
  for (const env of [
    { COSIGN_STRIPE_LIVE_PAYOUT_WEBHOOK_ENABLED: undefined },
    { COSIGN_STRIPE_LIVE_PAYOUT_MODE: "test" },
    { COSIGN_BACKEND_ENV: "staging" },
    { SUPABASE_URL: backend + "/rest" },
    { STRIPE_LIVE_WEBHOOK_SECRET: secret },
    { STRIPE_LIVE_CONNECT_PAYOUT_WEBHOOK_SECRET: undefined, STRIPE_LIVE_WEBHOOK_SECRET: secret },
  ]) {
    const { calls, send } = fixture({ env });
    assert.equal((await send()).status, 404);
    assert.equal(calls.length, 0);
  }
  const invalidMethod = fixture({ method: "GET" });
  assert.equal((await invalidMethod.send()).status, 405);
  const { calls, send, handler } = fixture();
  const payload = JSON.stringify(event());
  assert.equal((await send(payload, { Origin: "https://example.invalid" })).status, 403);
  assert.equal((await send(payload + "\n", { "stripe-signature": signature(payload) })).status, 400);
  assert.equal((await send(payload, { "stripe-signature": signature(payload, stamp - 301) })).status, 400);
  assert.equal((await send(payload, { "stripe-signature": signature(payload, stamp, "wrong") })).status, 400);
  const streamed = new ReadableStream({ start(controller) {
    controller.enqueue(new Uint8Array(256 * 1024 + 1));
    controller.close();
  } });
  const request = new Request(backend, { method: "POST", body: streamed, duplex: "half" });
  assert.equal((await handler(request)).status, 413);
  assert.equal(calls.length, 0);
});

test("binds signed paid, failed, or canceled evidence to the connected account, withdrawal, and exact payout", async () => {
  for (const eventStatus of ["paid", "failed", "canceled"]) {
    const { send, calls } = fixture({ reduce: (count) => Response.json({ accepted: true, duplicate: count > 1 }) });
    const raw = JSON.stringify(event({ type: `payout.${eventStatus}`, payout: { status: eventStatus } }), null, 2);
    for (const duplicate of [false, true]) {
      const response = await send(raw);
      assert.deepEqual(await response.json(), { received: true, duplicate });
      assert.equal(response.status, 200);
    }
    assert.equal(calls.length, 2);
    const [first, retry] = calls;
    assert.equal(first.url, backend + "/rest/v1/rpc/apply_verified_creator_wallet_live_payout_event");
    assert.equal(first.headers.apikey, "sb_secret_fixture");
    assert.equal(first.body, retry.body);
    assert.equal(first.redirect, "error");
    assert.deepEqual(JSON.parse(first.body), {
      p_provider_event_id: "evt_ConnectedPayout",
      p_payload_sha256: createHash("sha256").update(raw).digest("hex"),
      p_withdrawal_id: withdrawalID, p_connected_account_id: "acct_ConnectedFixture",
      p_payout_id: "po_Fixture", p_event_status: eventStatus, p_amount_minor: 9760,
      p_currency_code: "USD", p_occurred_at: new Date((stamp - 30) * 1000).toISOString(),
    });
  }
});

test("ignores unrelated events and rejects malformed, Test-mode or automatic payout evidence", async () => {
  const { send, calls } = fixture();
  for (const value of [event({ type: "payout.updated" }), event({ payout: { metadata: {} } })]) {
    const response = await send(JSON.stringify(value));
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { received: true, ignored: true });
  }
  for (const value of [
    event({ livemode: false }), event({ created: Number.MAX_SAFE_INTEGER }),
    event({ account: null }), event({ account: "acct_wrong/path" }), event({ context: "acct_Unexpected" }),
    event({ payout: { id: "po_malformed/path" } }), event({ payout: { livemode: false } }),
    event({ payout: { status: "pending" } }), event({ payout: { automatic: true } }),
    event({ type: "payout.canceled", payout: { status: "failed" } }),
    event({ payout: { method: "instant" } }), event({ payout: { currency: "USD" } }),
    event({ payout: { amount: "9760" } }), event({ payout: { amount: 0 } }),
    event({ payout: { amount: Number.MAX_SAFE_INTEGER + 1 } }),
    event({ payout: { metadata: { cosign_withdrawal_id: withdrawalID } } }),
    event({ payout: { metadata: { cosign_withdrawal_id: withdrawalID, cosign_provider_mode: "test" } } }),
  ]) assert.equal((await send(JSON.stringify(value))).status, 400);
  assert.equal(calls.length, 0);
});

test("retains exact positive safe-integer payout amounts above the charge API's limit", async () => {
  const { send, calls } = fixture();
  const amount = 100_000_001;
  assert.equal((await send(JSON.stringify(event({ payout: { amount } })))).status, 200);
  assert.equal(JSON.parse(calls[0].body).p_amount_minor, amount);
});

test("failed, out-of-order, timed out, or malformed RPC receipts leave Stripe delivery retryable", async () => {
  for (const reduce of [
    () => { throw new Error("Fixture timeout after write"); },
    () => Response.json({ code: "55000", message: "payout receipt not yet recorded" }, { status: 400 }),
    () => Response.json({ accepted: false, duplicate: false }),
    () => Response.json({ accepted: true }),
    () => Response.json([{ accepted: true, duplicate: false }]),
  ]) {
    const { calls, send } = fixture({ reduce });
    assert.equal((await send()).status, 503);
    assert.equal(calls.length, 1);
  }
});
