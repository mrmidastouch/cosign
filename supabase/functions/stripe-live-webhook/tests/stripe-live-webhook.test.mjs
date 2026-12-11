import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import test from "node:test";
import { createStripeLiveWebhookHandler } from "../../_shared/stripe-live-webhook.mjs";

const backend = "https://hecmarjdbxnconcipnxp.supabase.co";
const secret = "whsec_local_live_capture_fixture_only";
const clock = 1796316000000;
const timestamp = clock / 1000;
const obligationID = "a8c8b6b0-c4f3-4a16-8b4a-a22d26d3b4be";
const quoteID = "04a8cd0e-6de5-4f8c-bdad-f3e9fb18b802";
const settings = {
  COSIGN_STRIPE_LIVE_WEBHOOK_ENABLED: "true",
  COSIGN_STRIPE_LIVE_WEBHOOK_MODE: "live",
  COSIGN_BACKEND_ENV: "production",
  SUPABASE_URL: backend,
  SUPABASE_SERVICE_ROLE_KEY: "sb_secret_unit_fixture",
  STRIPE_LIVE_WEBHOOK_SECRET: secret,
};
const receipt = {
  obligation_id: obligationID, funding_status: "received", payment_version: 2, duplicate: false,
};

function event({ intent, ...overrides } = {}) {
  return {
    id: "evt_captureFixture",
    object: "event",
    type: "payment_intent.succeeded",
    created: timestamp - 1,
    livemode: true,
    data: {
      object: {
        id: "pi_captureFixture",
        latest_charge: "ch_captureFixture",
        object: "payment_intent",
        status: "succeeded",
        livemode: true,
        amount: 10382,
        amount_received: 10382,
        currency: "usd",
        metadata: {
          cosign_obligation_id: obligationID, cosign_payment_quote_id: quoteID, cosign_contract_version: "4",
        },
        description: "Campaña de prueba",
        ...intent,
      },
    },
    ...overrides,
  };
}

function signedHeader(payload, at = timestamp) {
  const digest = createHmac("sha256", secret).update(`${at}.${payload}`).digest("hex");
  return `t=${at},v1=${digest}`;
}

function fixture({ env, reduce = () => Response.json([receipt]) } = {}) {
  const calls = [];
  const handle = createStripeLiveWebhookHandler({
    env: { ...settings, ...env },
    now: () => clock,
    fetcher: async (url, options) => {
      calls.push({ url, ...options });
      return reduce(calls.length);
    },
  });
  function send(payload = JSON.stringify(event()), headers = {}) {
    return handle(new Request(`${backend}/functions/v1/stripe-live-webhook`, {
      method: "POST",
      headers: { "stripe-signature": signedHeader(payload), ...headers },
      body: payload,
    }));
  }
  return { handle, send, calls };
}

test("requires the pinned Production host, explicit Live flag, and dedicated signing secret", async () => {
  for (const env of [
    { COSIGN_STRIPE_LIVE_WEBHOOK_ENABLED: undefined },
    { COSIGN_STRIPE_LIVE_WEBHOOK_MODE: "test" },
    { COSIGN_BACKEND_ENV: "staging" },
    { SUPABASE_URL: "https://uezrfdruqotvwzlzglqi.supabase.co" },
    { SUPABASE_URL: `${backend}/rest` },
    { STRIPE_LIVE_WEBHOOK_SECRET: undefined, STRIPE_TEST_WEBHOOK_SECRET: secret },
  ]) {
    const { send, calls } = fixture({ env });
    assert.equal((await send()).status, 404);
    assert.equal(calls.length, 0);
  }
});

test("passes only the bound capture facts and raw payload hash to the service-role RPC", async () => {
  const { send, calls } = fixture({
    reduce: (count) => Response.json([{ ...receipt, duplicate: count > 1 }]),
  });
  const payload = JSON.stringify(event(), null, 2);
  for (const duplicate of [false, true]) {
    const response = await send(payload);
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { received: true, duplicate });
  }
  assert.equal(calls.length, 2);
  assert.equal(calls[0].url, `${backend}/rest/v1/rpc/apply_verified_stripe_live_payment_succeeded_event`);
  assert.equal(calls[0].headers.apikey, settings.SUPABASE_SERVICE_ROLE_KEY);
  assert.equal(calls[0].headers.Authorization, undefined);
  assert.equal(calls[0].redirect, "error");
  assert.equal(calls[0].body, calls[1].body);
  assert.deepEqual(JSON.parse(calls[0].body), {
    p_obligation_id: obligationID,
    p_quote_id: quoteID,
    p_payment_intent_id: "pi_captureFixture",
    p_charge_id: "ch_captureFixture",
    p_contract_version: 4,
    p_provider_event_id: "evt_captureFixture",
    p_occurred_at: new Date((timestamp - 1) * 1000).toISOString(),
    p_charge_amount_minor: 10382,
    p_currency_code: "USD",
    p_payload_sha256: createHash("sha256").update(payload).digest("hex"),
  });
});

test("rejects altered raw payloads, stale signatures, browser origins and oversized streams", async () => {
  const { handle, send, calls } = fixture();
  const payload = JSON.stringify(event());
  assert.equal((await send(`${payload}\n`, { "stripe-signature": signedHeader(payload) })).status, 400);
  assert.equal((await send(payload, { "stripe-signature": signedHeader(payload, timestamp - 301) })).status, 400);
  assert.equal((await send(payload, { origin: "https://example.invalid" })).status, 403);
  const body = new ReadableStream({ start(controller) {
    controller.enqueue(new Uint8Array(256 * 1024 + 1));
    controller.close();
  } });
  const oversized = new Request(`${backend}/functions/v1/stripe-live-webhook`, { method: "POST", body, duplex: "half" });
  assert.equal((await handle(oversized)).status, 413);
  assert.equal(calls.length, 0);
});

test("rejects Test, uncaptured, incomplete, or routed Stripe charges and ignores unrelated events", async () => {
  const { send, calls } = fixture();
  for (const rejected of [
    event({ livemode: false }), event({ intent: { livemode: false } }),
    event({ intent: { status: "requires_capture" } }), event({ intent: { amount_received: 9000 } }),
    event({ intent: { latest_charge: null } }), event({ intent: { on_behalf_of: "acct_fixture" } }),
    event({ intent: { metadata: { cosign_obligation_id: obligationID } } }),
    event({ created: Number.MAX_SAFE_INTEGER }),
  ]) assert.equal((await send(JSON.stringify(rejected))).status, 400);
  for (const ignored of [
    event({ type: "charge.refunded" }), event({ account: "acct_fixture" }),
    event({ context: "acct_fixture" }), event({ intent: { metadata: {} } }),
  ]) {
    const response = await send(JSON.stringify(ignored));
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { received: true, ignored: true });
  }
  assert.equal(calls.length, 0);
});

test("keeps Stripe retries available until the exact receipt is durably confirmed", async () => {
  for (const reduce of [
    () => { throw new Error("fixture interrupted after writing"); },
    () => Response.json({ message: "stripe_live_payment_capture_not_configured" }, { status: 400 }),
    () => Response.json([{ ...receipt, obligation_id: quoteID }]),
    () => Response.json([{ ...receipt, funding_status: "cleared" }]),
    () => Response.json([receipt, receipt]),
  ]) {
    const { send, calls } = fixture({ reduce });
    assert.equal((await send()).status, 503);
    assert.equal(calls.length, 1);
  }
});

const reversalRPC = `${backend}/rest/v1/rpc/apply_verified_stripe_live_payment_reversal`;
const reversalReceipt = { obligation_id: obligationID, funding_status: "returned", ignored: false, duplicate: false };
const ignoredReceipt = { obligation_id: null, funding_status: null, ignored: true, duplicate: false };

function reversalEvent({ adjustment, type = "refund.created", ...overrides } = {}) {
  const isDispute = type.startsWith("charge.dispute.");
  return {
    id: "evt_reversalFixture",
    object: "event",
    type,
    created: timestamp - 30,
    livemode: true,
    data: {
      object: {
        object: isDispute ? "dispute" : "refund",
        id: isDispute ? "du_fixtureDispute" : "re_fixtureRefund",
        status: isDispute ? "lost" : "succeeded",
        ...(isDispute ? { livemode: true } : {}),
        charge: "ch_captureFixture",
        payment_intent: "pi_captureFixture",
        created: timestamp - 60,
        amount: 5000,
        currency: "usd",
        ...adjustment,
      },
    },
    ...overrides,
  };
}

test("passes only the signed refund evidence and handles same and distinct delivery replays", async () => {
  const { send, calls } = fixture({
    reduce: (count) => Response.json([{ ...reversalReceipt, duplicate: count > 1 }]),
  });
  const created = JSON.stringify(reversalEvent(), null, 2);
  const updated = JSON.stringify(reversalEvent({
    type: "refund.updated", id: "evt_followupFixture", created: timestamp - 5,
    adjustment: { livemode: true, charge: { id: "ch_captureFixture" }, payment_intent: { id: "pi_captureFixture" } },
  }));
  for (const [payload, duplicate] of [[created, false], [created, true], [updated, true]]) {
    const response = await send(payload);
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { received: true, duplicate });
  }
  assert.equal(calls.length, 3);
  assert.equal(calls[0].body, calls[1].body);
  const projected = {
    p_charge_id: "ch_captureFixture",
    p_payment_intent_id: "pi_captureFixture",
    p_provider_adjustment_id: "re_fixtureRefund",
    p_event_type: "refund",
    p_provider_event_id: "evt_reversalFixture",
    p_occurred_at: new Date((timestamp - 30) * 1000).toISOString(),
    p_gross_minor: 5000,
    p_currency_code: "USD",
    p_payload_sha256: createHash("sha256").update(created).digest("hex"),
  };
  for (const call of calls) {
    assert.equal(call.url, reversalRPC);
    assert.equal(call.method, "POST");
    assert.equal(call.headers.apikey, settings.SUPABASE_SERVICE_ROLE_KEY);
    assert.equal(call.redirect, "error");
  }
  assert.deepEqual(JSON.parse(calls[0].body), projected);
  assert.deepEqual(JSON.parse(calls[2].body), {
    ...projected,
    p_provider_event_id: "evt_followupFixture",
    p_occurred_at: new Date((timestamp - 5) * 1000).toISOString(),
    p_payload_sha256: createHash("sha256").update(updated).digest("hex"),
  });
});

test("processes a final lost du_ or dp_ dispute with a nullable PaymentIntent reference", async () => {
  for (const id of ["du_fixtureDispute", "dp_fixtureDispute"]) {
    const { send, calls } = fixture({ reduce: () => Response.json([reversalReceipt]) });
    const payload = JSON.stringify(reversalEvent({
      type: "charge.dispute.closed", adjustment: { id, payment_intent: null },
    }));
    assert.equal((await send(payload)).status, 200);
    const applied = JSON.parse(calls[0].body);
    assert.equal(applied.p_event_type, "chargeback");
    assert.equal(applied.p_payment_intent_id, null);
    assert.equal(applied.p_provider_adjustment_id, id);
  }
});

test("acknowledges non-final or irrelevant events without dispatching the reducer", async () => {
  const { send, calls } = fixture();
  const ignored = [
    ...["pending", "requires_action", "failed", "canceled", null].map((status) => reversalEvent({ adjustment: { status } })),
    ...["won", "needs_response", "warning_closed"].map((status) => reversalEvent({
      type: "charge.dispute.closed", adjustment: { status },
    })),
    reversalEvent({ type: "charge.dispute.updated" }),
    reversalEvent({ type: "charge.dispute.created" }),
    reversalEvent({ type: "charge.refunded" }),
    reversalEvent({ account: "acct_connected" }),
    reversalEvent({ context: "acct_connected" }),
  ];
  for (const event of ignored) {
    const response = await send(JSON.stringify(event));
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), { received: true, ignored: true });
  }
  assert.equal(calls.length, 0);
});

test("rejects invalid or Test-mode reversal envelopes and terminal object evidence", async () => {
  const { send, calls } = fixture();
  for (const rejected of [
    reversalEvent({ livemode: false }),
    reversalEvent({ created: Number.MAX_SAFE_INTEGER }),
    reversalEvent({ adjustment: { object: "charge" } }),
    reversalEvent({ adjustment: { livemode: false } }),
    reversalEvent({ adjustment: { livemode: null } }),
    reversalEvent({ adjustment: { id: "evt_notRefund" } }),
    reversalEvent({ adjustment: { charge: null } }),
    reversalEvent({ adjustment: { charge: "ch_injected/path" } }),
    reversalEvent({ adjustment: { payment_intent: {} } }),
    reversalEvent({ adjustment: { payment_intent: 1 } }),
    reversalEvent({ adjustment: { amount: "5000" } }),
    reversalEvent({ adjustment: { amount: 0 } }),
    reversalEvent({ adjustment: { currency: "USD" } }),
    reversalEvent({ adjustment: { status: undefined } }),
    reversalEvent({ type: "charge.dispute.closed", adjustment: { livemode: false } }),
    reversalEvent({ type: "charge.dispute.closed", adjustment: { livemode: undefined } }),
  ]) assert.equal((await send(JSON.stringify(rejected))).status, 400);

  const payload = JSON.stringify(reversalEvent());
  assert.equal((await send(payload, { "stripe-signature": signedHeader(JSON.stringify(reversalEvent({ id: "evt_other" }))) })).status, 400);
  assert.equal(calls.length, 0);
});

test("accepts unrelated or still received/cleared reversal results only in canonical shape", async () => {
  for (const result of [
    ignoredReceipt,
    { ...reversalReceipt, funding_status: "received" },
    { ...reversalReceipt, funding_status: "cleared" },
  ]) {
    const { send, calls } = fixture({ reduce: () => Response.json([result]) });
    const response = await send(JSON.stringify(reversalEvent({ adjustment: { payment_intent: undefined } })));
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), result.ignored
      ? { received: true, ignored: true } : { received: true, duplicate: false });
    assert.equal(JSON.parse(calls[0].body).p_payment_intent_id, null);
  }
});

test("allows Stripe retry after reversal adapter timeouts or malformed or out-of-order receipts", async () => {
  for (const reduce of [
    () => { throw new Error("fixture timed out after possible commit"); },
    () => Response.json({ message: "stripe_live_payment_reversal_capture_pending" }, { status: 400 }),
    () => Response.json([{ ...ignoredReceipt, obligation_id: obligationID }]),
    () => Response.json([{ ...ignoredReceipt, funding_status: "received" }]),
    () => Response.json([{ ...ignoredReceipt, duplicate: true }]),
    () => Response.json([{ ...reversalReceipt, obligation_id: "pi_unexpectedEcho" }]),
    () => Response.json([{ ...reversalReceipt, funding_status: "not_received" }]),
    () => Response.json([{ ...reversalReceipt, ignored: undefined }]),
    () => Response.json([{ ...reversalReceipt, duplicate: "true" }]),
    () => Response.json([reversalReceipt, reversalReceipt]),
    () => Response.json([reversalReceipt], { status: 500 }),
  ]) {
    const { send, calls } = fixture({ reduce });
    const response = await send(JSON.stringify(reversalEvent()));
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { error: "payment_event_unavailable" });
    assert.equal(calls.length, 1);
    assert.equal(calls[0].url, reversalRPC);
  }
});

const disputeEnv = { COSIGN_STRIPE_LIVE_DISPUTE_HOLDS_ENABLED: "true" };
const disputeRPC = backend + "/rest/v1/rpc/apply_verified_stripe_live_dispute_state";

function formalDispute(suffix, status, overrides = {}) {
  const { adjustment, ...envelope } = overrides;
  return reversalEvent({
    type: `charge.dispute.${suffix}`,
    adjustment: { status, ...adjustment },
    ...envelope,
  });
}

test("dispute holds are off by default and the old lost-dispute path still runs", async () => {
  for (const setting of [undefined, "false", "TRUE"]) {
    const { send, calls } = fixture({
      env: { COSIGN_STRIPE_LIVE_DISPUTE_HOLDS_ENABLED: setting },
      reduce: () => Response.json([reversalReceipt]),
    });
    for (const [suffix, status] of [
      ["created", "needs_response"], ["updated", "under_review"],
      ["funds_withdrawn", "needs_response"], ["funds_reinstated", "won"], ["closed", "won"],
    ]) {
      const response = await send(JSON.stringify(formalDispute(suffix, status)));
      assert.equal(response.status, 200);
      assert.deepEqual(await response.json(), { received: true, ignored: true });
    }
    assert.equal(calls.length, 0);
    assert.equal((await send(JSON.stringify(formalDispute("closed", "lost")))).status, 200);
    assert.equal(calls.length, 1);
    assert.equal(calls[0].url, reversalRPC);
    assert.equal(JSON.parse(calls[0].body).p_event_type, "chargeback");
  }
});

test("formal dispute status and exact signed evidence route to one gated reducer", async () => {
  const cases = [
    ["created", "needs_response"], ["updated", "under_review"],
    ["updated", "appeal_needs_response"], ["updated", "appeal_under_review"],
    ["funds_withdrawn", "needs_response"], ["funds_reinstated", "won"],
    ["closed", "won"], ["closed", "lost"],
  ];
  for (const [suffix, status] of cases) {
    const { send, calls } = fixture({ env: disputeEnv, reduce: (count) => Response.json([{
      obligation_id: obligationID,
      funding_status: status === "lost" ? "returned" : "received",
      ignored: false, duplicate: count > 1,
    }]) });
    const signed = JSON.stringify(formalDispute(suffix, status, {
      adjustment: { charge: { id: "ch_captureFixture" }, payment_intent: { id: "pi_captureFixture" } },
    }), null, 2);
    for (const duplicate of [false, true]) {
      const response = await send(signed);
      assert.equal(response.status, 200);
      assert.deepEqual(await response.json(), { received: true, duplicate });
    }
    assert.equal(calls.length, 2);
    const [first, replay] = calls;
    assert.equal(first.url, disputeRPC);
    assert.equal(first.redirect, "error");
    assert.equal(first.headers.apikey, settings.SUPABASE_SERVICE_ROLE_KEY);
    assert.equal(first.body, replay.body);
    assert.deepEqual(JSON.parse(first.body), {
      p_charge_id: "ch_captureFixture", p_payment_intent_id: "pi_captureFixture",
      p_dispute_id: "du_fixtureDispute", p_event_id: "evt_reversalFixture",
      p_occurred_at: new Date((timestamp - 30) * 1000).toISOString(),
      p_gross_minor: 5000, p_currency_code: "USD", p_dispute_status: status,
      p_dispute_event: suffix, p_payload_sha256: createHash("sha256").update(signed).digest("hex"),
    });
  }
});

test("informal inquiries, prevented disputes, and connected or out-of-scope envelopes cannot affect holds", async () => {
  const { send, calls } = fixture({ env: disputeEnv });
  for (const event of [
    ...["warning_needs_response", "warning_under_review", "warning_closed", "prevented"].map(
      (status) => formalDispute("updated", status),
    ),
    formalDispute("created", "needs_response", { account: "acct_external" }),
    formalDispute("closed", "lost", { context: "acct_external" }),
    formalDispute("unexpected", "needs_response"),
  ]) {
    const result = await send(JSON.stringify(event));
    assert.equal(result.status, 200);
    assert.deepEqual(await result.json(), { received: true, ignored: true });
  }
  assert.equal(calls.length, 0);
});

test("dispute holds require authentic Live evidence and ignore only documented informal statuses", async () => {
  const { send, calls } = fixture({ env: disputeEnv });
  for (const event of [
    formalDispute("closed", "warning_unknown"),
    formalDispute("closed", "under_review"),
    formalDispute("created", "unknown"),
    formalDispute("created", null),
    formalDispute("created", "needs_response", { livemode: false }),
    formalDispute("created", "needs_response", { adjustment: { livemode: false } }),
    formalDispute("created", "needs_response", { adjustment: { livemode: undefined } }),
    formalDispute("updated", "under_review", { adjustment: { object: "refund" } }),
    formalDispute("closed", "lost", { adjustment: { id: "re_Unexpected" } }),
    formalDispute("closed", "lost", { adjustment: { charge: null } }),
    formalDispute("closed", "lost", { adjustment: { charge: { id: "ch_Unsafe/route" } } }),
    formalDispute("closed", "lost", { adjustment: { payment_intent: {} } }),
    formalDispute("closed", "lost", { adjustment: { currency: "USD" } }),
    formalDispute("closed", "lost", { adjustment: { amount: 0 } }),
    formalDispute("closed", "lost", { adjustment: { amount: "5000" } }),
    formalDispute("closed", "lost", { created: Number.MAX_SAFE_INTEGER }),
  ]) {
    assert.equal((await send(JSON.stringify(event))).status, 400);
  }
  const signed = JSON.stringify(formalDispute("created", "needs_response"));
  assert.equal((await send(signed + "\n", { "stripe-signature": signedHeader(signed) })).status, 400);
  assert.equal(calls.length, 0);
});

test("dispute receipt tolerates nullable PaymentIntent and retries when the reducer cannot confirm", async () => {
  const payload = JSON.stringify(formalDispute("updated", "under_review", {
    adjustment: { id: "dp_LegacyFixture", payment_intent: null },
  }));
  const unbound = fixture({ env: disputeEnv, reduce: () => Response.json([ignoredReceipt]) });
  const ignored = await unbound.send(payload);
  assert.equal(ignored.status, 200);
  assert.deepEqual(await ignored.json(), { received: true, ignored: true });
  assert.equal(JSON.parse(unbound.calls[0].body).p_payment_intent_id, null);
  assert.equal(JSON.parse(unbound.calls[0].body).p_dispute_id, "dp_LegacyFixture");

  for (const reduce of [
    () => { throw new Error("fixture timeout"); },
    () => Response.json({ code: "55000" }, { status: 400 }),
    () => Response.json([{ ...ignoredReceipt, obligation_id: obligationID }]),
    () => Response.json([{ ...reversalReceipt, funding_status: "not_received" }]),
    () => Response.json([reversalReceipt, reversalReceipt]),
  ]) {
    const { send, calls } = fixture({ env: disputeEnv, reduce });
    const response = await send(payload);
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), { error: "payment_event_unavailable" });
    assert.equal(calls.length, 1);
    assert.equal(calls[0].url, disputeRPC);
  }
});

test("enabling dispute holds does not change capture or refund reducers", async () => {
  const capture = fixture({ env: disputeEnv });
  assert.equal((await capture.send()).status, 200);
  assert.equal(capture.calls[0].url, backend + "/rest/v1/rpc/apply_verified_stripe_live_payment_succeeded_event");
  const refund = fixture({ env: disputeEnv, reduce: () => Response.json([reversalReceipt]) });
  assert.equal((await refund.send(JSON.stringify(reversalEvent()))).status, 200);
  assert.equal(refund.calls[0].url, reversalRPC);
  assert.equal(JSON.parse(refund.calls[0].body).p_event_type, "refund");
});
