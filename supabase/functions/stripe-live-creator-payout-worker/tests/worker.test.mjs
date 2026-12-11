import assert from "node:assert/strict";
import test from "node:test";
import { createStripeLiveCreatorPayoutWorkerHandler } from "../../_shared/stripe-live-creator-payout-worker.mjs";

const backend = "https://hecmarjdbxnconcipnxp.supabase.co";
const stripe = "https://api.stripe.com/v1";
const workerSecret = "fixture-creator-payout-worker-secret";
const env = {
  SUPABASE_URL: backend, SUPABASE_SERVICE_ROLE_KEY: "sb_secret_fixture",
  COSIGN_BACKEND_ENV: "production", COSIGN_STRIPE_LIVE_PAYOUT_MODE: "live",
  COSIGN_STRIPE_LIVE_PAYOUT_ENABLED: "true", COSIGN_STRIPE_LIVE_PAYOUT_WEBHOOK_ENABLED: "true",
  STRIPE_LIVE_PAYOUT_WORKER_SECRET: workerSecret, STRIPE_LIVE_PAYOUT_SECRET_KEY: "rk_live_WorkerFixtureOnly",
  STRIPE_LIVE_CONNECT_PAYOUT_WEBHOOK_SECRET: "whsec_fixture_connected_payout_signing",
};
const now = Date.parse("2026-12-03T12:00:00Z");
const authorizationTime = new Date(now - 60_000).toISOString();
const reservation = "a8c8b6b0-c4f3-4a16-8b4a-a22d26d3b4bf";
const claim = {
  withdrawal_id: "a8c8b6b0-c4f3-4a16-8b4a-a22d26d3b4be",
  owner_user_id: "a8c8b6b0-c4f3-4a16-8b4a-a22d26d3b4ba",
  connected_account_id: "acct_FixtureConnected",
  connect_idempotency_key: "cosign_live_connect_" + reservation,
  payout_amount_minor: 9760, currency_code: "USD",
  lease_id: "a8c8b6b0-c4f3-4a16-8b4a-a22d26d3b4bb",
  stripe_transfer_id: null, transfer_authorized_at: null, payout_authorized_at: null,
};
const accountID = claim.connected_account_id;
const metadata = { cosign_withdrawal_id: claim.withdrawal_id, cosign_provider_mode: "live" };
const transfer = {
  id: "tr_FixtureTransfer", object: "transfer", livemode: true, amount: 9760, currency: "usd",
  destination: accountID, destination_payment: "py_FixturePayment", source_type: "card",
  source_transaction: null, reversed: false, amount_reversed: 0,
  transfer_group: "cosign_live_withdrawal_" + claim.withdrawal_id, metadata, created: now / 1000 - 40,
};
const transaction = {
  id: "txn_FixturePayment", object: "balance_transaction", type: "payment",
  source: transfer.destination_payment, currency: "usd", amount: 9760, fee: 0, net: 9760,
  status: "available", available_on: now / 1000, exchange_rate: null, balance_type: "payments",
};
const payout = {
  id: "po_FixturePayout", object: "payout", livemode: true, amount: 9760, currency: "usd",
  automatic: false, method: "standard", status: "pending", source_type: "card",
  metadata, created: now / 1000 - 35,
};
const account = {
  id: accountID, object: "account", details_submitted: true, payouts_enabled: true, country: "US",
  controller: {
    fees: { payer: "application" }, losses: { payments: "application" },
    stripe_dashboard: { type: "express" }, requirement_collection: "stripe",
  },
  capabilities: { transfers: "active" },
  requirements: { currently_due: [], past_due: [], pending_verification: [], disabled_reason: null },
  metadata: { cosign_environment: "production_live", cosign_connect_reservation: reservation },
};
const availableBalance = {
  object: "balance", livemode: true, available: [{ currency: "usd", amount: 10000, source_types: { card: 10000 } }],
};
const balanceSettings = (interval = "manual") => ({
  object: "balance_settings", payments: { payouts: { status: "enabled", schedule: { interval } } },
});

function fixture({
  config, job = claim, allowed = {}, accountResponse = account, transferResponse = transfer,
  transactionResponse = transaction, transactionList, payoutResponse = payout,
  balanceResponse = availableBalance, interval = "manual", settingsUpdate, transferList, payoutList,
  recordTransfer = true, recordPayout = true, updatedConnect = true, failure,
} = {}) {
  const calls = [];
  let schedule = interval;
  const handler = createStripeLiveCreatorPayoutWorkerHandler({
    env: { ...env, ...config },
    now: () => now,
    fetcher: async (url, init) => {
      const parsed = new URL(url);
      const path = parsed.pathname;
      const rpc = path.startsWith("/rest/v1/rpc/") ? path.split("/").at(-1) : null;
      const body = rpc ? JSON.parse(init.body) : init.body ? Object.fromEntries(new URLSearchParams(init.body)) : null;
      calls.push({ parsed, path, rpc, body, ...init });
      if (failure?.({ parsed, rpc, init })) throw new Error("Fixture provider timeout");
      if (parsed.origin === backend) {
        switch (rpc) {
          case "claim_creator_wallet_live_payout_work": return Response.json(job);
          case "authorize_creator_wallet_live_payout_step": return Response.json(allowed[body.p_step] ?? true);
          case "update_creator_stripe_live_connect_status": return Response.json(updatedConnect);
          case "record_creator_wallet_live_transfer": return Response.json(recordTransfer);
          case "record_creator_wallet_live_payout": return Response.json(recordPayout);
          default: throw new Error("Unexpected RPC");
        }
      }
      assert.equal(parsed.origin, "https://api.stripe.com");
      if (path === `/v1/accounts/${accountID}`) return Response.json(accountResponse);
      if (path === "/v1/balance_settings") {
        if (init.method === "POST") schedule = settingsUpdate ?? "manual";
        return Response.json(balanceSettings(schedule));
      }
      if (path === "/v1/transfers" && init.method === "GET") return Response.json(transferList ?? { object: "list", has_more: false, data: [] });
      if (path === "/v1/transfers" || path === `/v1/transfers/${transfer.id}`) return Response.json(transferResponse);
      if (path === "/v1/balance_transactions") return Response.json(transactionList ?? {
        object: "list", has_more: false, data: [transactionResponse],
      });
      if (path === "/v1/balance") return Response.json(balanceResponse);
      if (path === "/v1/payouts" && init.method === "GET") return Response.json(payoutList ?? { object: "list", has_more: false, data: [] });
      if (path === "/v1/payouts") return Response.json(payoutResponse);
      throw new Error("Unexpected Stripe path");
    },
  });
  function invoke({ token = workerSecret, method = "POST", body, headers } = {}) {
    return handler(new Request(backend + "/functions/v1/stripe-live-creator-payout-worker", {
      method, body, headers: { Authorization: `Bearer ${token}`, ...headers },
    }));
  }
  return { calls, invoke };
}

function providerPosts(calls) {
  return calls.filter((call) => call.parsed.origin !== backend && call.method === "POST");
}

const transferBound = { ...claim, stripe_transfer_id: transfer.id, transfer_authorized_at: authorizationTime };

test("worker gates on dedicated authenticated Live credentials and the connected payout webhook", async () => {
  const inactive = [
    { COSIGN_STRIPE_LIVE_PAYOUT_ENABLED: undefined },
    { COSIGN_STRIPE_LIVE_PAYOUT_WEBHOOK_ENABLED: undefined },
    { COSIGN_STRIPE_LIVE_PAYOUT_MODE: "test" },
    { COSIGN_BACKEND_ENV: "staging" },
    { SUPABASE_URL: backend + ".example.invalid" },
    { SUPABASE_URL: backend + "/rest" },
    { STRIPE_LIVE_PAYOUT_SECRET_KEY: "sk_live_WrongKeyKind" },
    { STRIPE_LIVE_PAYOUT_SECRET_KEY: "rk_test_WrongMode" },
    { STRIPE_LIVE_CONNECT_PAYOUT_WEBHOOK_SECRET: undefined },
    { STRIPE_LIVE_CONNECT_ONBOARDING_SECRET_KEY: env.STRIPE_LIVE_PAYOUT_SECRET_KEY },
    { STRIPE_LIVE_WEBHOOK_SECRET: env.STRIPE_LIVE_CONNECT_PAYOUT_WEBHOOK_SECRET },
  ];
  for (const config of inactive) {
    const { calls, invoke } = fixture({ config });
    assert.equal((await invoke()).status, 404);
    assert.equal(calls.length, 0);
  }
  const { calls, invoke } = fixture();
  assert.equal((await invoke({ token: "invalid" })).status, 401);
  assert.equal((await invoke({ method: "GET" })).status, 405);
  assert.equal((await invoke({ headers: { Origin: "https://example.invalid" } })).status, 403);
  assert.equal((await invoke({ body: JSON.stringify({ withdrawal_id: claim.withdrawal_id }) })).status, 400);
  assert.equal(calls.length, 0);
});

test("rejects malformed claim and returns idle without a claim", async () => {
  const idle = fixture({ job: null });
  assert.deepEqual(await (await idle.invoke()).json(), { ok: true, result: "idle" });
  assert.equal(idle.calls.length, 1);
  for (const job of [
    [claim], { ...claim, payout_amount_minor: 0 }, { ...claim, payout_amount_minor: Number.MAX_SAFE_INTEGER + 1 },
    { ...claim, connected_account_id: "acct_wrong/path" }, { ...claim, payout_authorized_at: authorizationTime },
    { ...claim, connect_idempotency_key: "cosign_test_connect_" + reservation },
  ]) {
    const { calls, invoke } = fixture({ job });
    assert.equal((await invoke()).status, 503);
    assert.equal(calls.length, 1);
  }
});

test("authorizes setup, exact transfer, and standard connected payout, then waits for webhook", async () => {
  const { calls, invoke } = fixture({ interval: "daily" });
  const response = await invoke({ body: "{}" });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true, result: "awaiting_webhook" });
  const posts = providerPosts(calls);
  assert.deepEqual(posts.map(({ path }) => path), ["/v1/balance_settings", "/v1/transfers", "/v1/payouts"]);
  for (const [post, step] of posts.map((post, index) => [post, ["setup", "transfer", "payout"][index]])) {
    const authorization = calls[calls.indexOf(post) - 1];
    assert.equal(authorization.rpc, "authorize_creator_wallet_live_payout_step");
    assert.deepEqual(JSON.parse(authorization.body), {
      p_withdrawal_id: claim.withdrawal_id, p_lease_id: claim.lease_id, p_step: step,
    });
    assert.equal(post.headers.Authorization, "Bearer rk_live_WorkerFixtureOnly");
    assert.equal(post.redirect, "error");
  }
  assert.deepEqual(Object.fromEntries(new URLSearchParams(posts[0].body)), {
    "payments[payouts][schedule][interval]": "manual",
  });
  assert.equal(posts[0].headers["Stripe-Account"], accountID);
  assert.equal(posts[1].headers["Stripe-Account"], undefined);
  assert.equal(posts[1].headers["Idempotency-Key"], "cosign_live_transfer_" + claim.withdrawal_id);
  assert.deepEqual(Object.fromEntries(new URLSearchParams(posts[1].body)), {
    amount: "9760", currency: "usd", source_type: "card", destination: accountID,
    "metadata[cosign_withdrawal_id]": claim.withdrawal_id, "metadata[cosign_provider_mode]": "live",
    transfer_group: transfer.transfer_group,
  });
  assert.equal(posts[2].headers["Stripe-Account"], accountID);
  assert.equal(posts[2].headers["Idempotency-Key"], "cosign_live_payout_" + claim.withdrawal_id);
  assert.deepEqual(Object.fromEntries(new URLSearchParams(posts[2].body)), {
    amount: "9760", currency: "usd", source_type: "card", method: "standard", description: "Cosign creator withdrawal",
    "metadata[cosign_withdrawal_id]": claim.withdrawal_id, "metadata[cosign_provider_mode]": "live",
  });
  for (const path of ["/v1/balance_transactions", "/v1/balance"]) {
    const proof = calls.find((call) => call.path === path);
    assert.equal(proof.headers["Stripe-Account"], accountID);
    assert.ok(calls.indexOf(proof) < calls.indexOf(posts[2]));
  }
  const transactionCall = calls.find(({ path }) => path === "/v1/balance_transactions");
  assert.equal(transactionCall.parsed.searchParams.get("source"), transfer.destination_payment);
  assert.ok(!calls.some(({ rpc }) => rpc === "apply_verified_creator_wallet_live_payout_event"));
  for (const [kind, providerID] of [["transfer", transfer.id], ["payout", payout.id]]) {
    const receipt = calls.find(({ rpc }) => rpc === "record_creator_wallet_live_" + kind);
    assert.deepEqual(JSON.parse(receipt.body), {
      p_withdrawal_id: claim.withdrawal_id, p_lease_id: claim.lease_id, p_connected_account_id: accountID,
      [`p_${kind}_id`]: providerID, p_amount_minor: 9760, p_currency_code: "USD",
    });
  }
});

test("provider writes stop on refused authorization, invalid schedule, or unverified Connect status", async () => {
  for (const [settings, expectedPosts] of [
    [{ interval: "daily", allowed: { setup: false } }, []],
    [{ interval: "daily", settingsUpdate: "weekly" }, ["/v1/balance_settings"]],
    [{ interval: "daily", job: transferBound }, []],
    [{ allowed: { transfer: false } }, []],
    [{ allowed: { payout: false } }, ["/v1/transfers"]],
    [{ accountResponse: { ...account, payouts_enabled: false } }, []],
    [{ accountResponse: { ...account, requirements: { ...account.requirements, disabled_reason: "requirements.past_due" } } }, []],
    [{ updatedConnect: false }, []],
  ]) {
    const { calls, invoke } = fixture(settings);
    assert.deepEqual(await (await invoke()).json(), { ok: true, result: "deferred" });
    assert.deepEqual(providerPosts(calls).map(({ path }) => path), expectedPosts);
  }
});

test("holds a pending exact transfer or insufficient connected card balance without a payout POST", async () => {
  for (const overrides of [
    { transferResponse: { ...transfer, destination_payment: null } },
    { transactionList: { object: "list", has_more: false, data: [] } },
    { transactionResponse: { ...transaction, status: "pending" } },
    { transactionResponse: { ...transaction, available_on: now / 1000 + 1 } },
    { balanceResponse: { ...availableBalance, available: [{ currency: "usd", amount: 9000, source_types: { card: 9000 } }] } },
    { balanceResponse: { ...availableBalance, available: [{ currency: "usd", amount: 10000, source_types: { bank_account: 10000 } }] } },
  ]) {
    const { calls, invoke } = fixture({ job: transferBound, ...overrides });
    assert.deepEqual(await (await invoke()).json(), { ok: true, result: "deferred" });
    assert.equal(providerPosts(calls).length, 0);
  }
});

test("rejects mismatched provider evidence before sending money", async () => {
  for (const overrides of [
    { accountResponse: { ...account, id: "acct_Other" } },
    { accountResponse: { ...account, livemode: false } },
    { accountResponse: { ...account, metadata: { ...account.metadata, cosign_connect_reservation: claim.owner_user_id } } },
    { transferResponse: { ...transfer, destination: "acct_Other" } },
    { transferResponse: { ...transfer, amount_reversed: 1 } },
    { transferResponse: { ...transfer, livemode: false } },
    { transactionList: { object: "list", has_more: true, data: [transaction] } },
    { transactionList: { object: "list", has_more: false, data: [transaction, transaction] } },
    { transactionResponse: { ...transaction, source: "py_Other" } },
    { transactionResponse: { ...transaction, currency: "eur" } },
    { transactionResponse: { ...transaction, net: 9700 } },
    { transactionResponse: { ...transaction, balance_type: "issuing" } },
    { transactionResponse: { ...transaction, exchange_rate: 1 } },
    { balanceResponse: { ...availableBalance, livemode: false } },
  ]) {
    const { calls, invoke } = fixture({ job: transferBound, ...overrides });
    assert.equal((await invoke()).status, 503);
    assert.equal(providerPosts(calls).length, 0);
  }
});

test("recovers an already-created payout on the exact account before checking current balance", async () => {
  const job = { ...transferBound, payout_authorized_at: authorizationTime };
  const { calls, invoke } = fixture({
    job, balanceResponse: { ...availableBalance, available: [] },
    payoutList: { object: "list", has_more: false, data: [{ ...payout, status: "paid" }] },
    allowed: { payout: false },
  });
  assert.deepEqual(await (await invoke()).json(), { ok: true, result: "awaiting_webhook" });
  assert.equal(providerPosts(calls).length, 0);
  assert.equal(calls.length, 3);
  assert.equal(calls[1].path, "/v1/payouts");
  assert.equal(calls[1].headers["Stripe-Account"], accountID);
  assert.equal(calls[1].parsed.searchParams.get("created[gte]"), String(now / 1000 - 70));
  assert.equal(calls[2].rpc, "record_creator_wallet_live_payout");
});

test("recovers an already-created transfer without resending it and fails closed on ambiguous recovery", async () => {
  const job = { ...claim, transfer_authorized_at: authorizationTime };
  const recovered = fixture({ job, transferList: { object: "list", has_more: false, data: [transfer] } });
  assert.deepEqual(await (await recovered.invoke()).json(), { ok: true, result: "awaiting_webhook" });
  assert.deepEqual(providerPosts(recovered.calls).map(({ path }) => path), ["/v1/payouts"]);
  assert.equal(recovered.calls[1].parsed.searchParams.get("transfer_group"), transfer.transfer_group);

  for (const payoutList of [
    { object: "list", has_more: true, data: [] },
    { object: "list", has_more: false, data: [payout, { ...payout, id: "po_Another" }] },
    { object: "list", has_more: false, data: [{ ...payout, currency: "eur" }] },
    { object: "list", has_more: false, data: [{ ...payout, created: now / 1000 - 3600 }] },
  ]) {
    const ambiguous = fixture({ job: { ...transferBound, payout_authorized_at: authorizationTime }, payoutList });
    assert.equal((await ambiguous.invoke()).status, 503);
    assert.equal(providerPosts(ambiguous.calls).length, 0);
    assert.ok(!ambiguous.calls.some(({ rpc }) => rpc?.startsWith("record_")));
  }
});

test("blocks further writes when a Stripe call times out or exact receipt is unavailable", async () => {
  const timeout = fixture({ failure: ({ parsed, init }) => parsed.pathname === "/v1/transfers" && init.method === "POST" });
  assert.equal((await timeout.invoke()).status, 503);
  assert.deepEqual(providerPosts(timeout.calls).map(({ path }) => path), ["/v1/transfers"]);
  assert.ok(!timeout.calls.some(({ rpc }) => rpc?.startsWith("record_")));

  const unboundTransfer = fixture({ recordTransfer: false });
  assert.equal((await unboundTransfer.invoke()).status, 503);
  assert.deepEqual(providerPosts(unboundTransfer.calls).map(({ path }) => path), ["/v1/transfers"]);

  const invalidPayout = fixture({ payoutResponse: { ...payout, method: "instant" } });
  assert.equal((await invalidPayout.invoke()).status, 503);
  assert.ok(!invalidPayout.calls.some(({ rpc }) => rpc === "record_creator_wallet_live_payout"));
});
