import assert from "node:assert/strict";
import test from "node:test";
import { creatorWalletWithdrawalPreviewAllowed } from "../src/lib/creator-wallet-withdrawal-preview.ts";
import {
  commitWalletWithdrawal, getCancellableWithdrawal, getWalletWithdrawalReadiness, parseWithdrawalAmount,
  quoteWalletWithdrawal, readWithdrawalAttempt,
} from "../src/lib/supabase/creator-wallet-withdrawal.ts";

const quoteId = "50000000-0000-4000-8000-000000000001";
const requestId = "50000000-0000-4000-8000-000000000002";
const withdrawalId = "50000000-0000-4000-8000-000000000003";
const timestamp = "2026-11-25T17:30:00.000000Z";
const terms = { currency_code: "USD", amount_minor: 10000, cosign_fee_minor: 25, stripe_fee_minor: 130, payout_amount_minor: 9845 };
const quote = { ...terms, quote_id: quoteId, expires_at: timestamp };
const record = { ...terms, quote_id: quoteId, request_id: requestId, withdrawal_id: withdrawalId,
  requested_at: timestamp, cancelled_at: null, status: "requested" };
const reserve = { operation: "reserve", quote, requestId };
const cancel = { operation: "cancel", record };
const cancelled = { ...record, status: "cancelled", payout_state: "cancelled", cancelled_at: timestamp };
const result = (data) => ({ data, error: null });
const transport = { data: null, error: { code: "", message: "Response lost" } };

function client(responses) {
  const calls = [];
  return { calls, rpc: async (name, args) => {
    calls.push([name, args]);
    assert.ok(responses.length, "unexpected withdrawal RPC");
    return responses.shift();
  } };
}

test("withdrawal controls require an explicit loopback development site and backend", () => {
  const site = "http://localhost:3000";
  const local = "http://127.0.0.1:54321";
  assert.equal(creatorWalletWithdrawalPreviewAllowed("true", "development", site, local), true);
  assert.equal(creatorWalletWithdrawalPreviewAllowed(undefined, "development", site, local), false);
  assert.equal(creatorWalletWithdrawalPreviewAllowed("true", "staging", site, local), false);
  assert.equal(creatorWalletWithdrawalPreviewAllowed("true", "production", site, local), false);
  assert.equal(creatorWalletWithdrawalPreviewAllowed("true", "development", "https://preview.example", local), false);
  assert.equal(creatorWalletWithdrawalPreviewAllowed("true", "development", site, "https://auth-staging.join-cosign.com"), false);
  assert.equal(creatorWalletWithdrawalPreviewAllowed("true", "development", site, `${local}/auth`), false);
});

test("amount entry has exact currency precision and rejects out-of-range or mixed formats", () => {
  assert.equal(parseWithdrawalAmount("100.01", "USD"), 10001);
  assert.equal(parseWithdrawalAmount("15,5", "USD"), 1550);
  assert.equal(parseWithdrawalAmount("1500", "JPY"), 1500);
  assert.equal(parseWithdrawalAmount("15.015", "KWD"), 15015);
  assert.equal(parseWithdrawalAmount("90071992547409.91", "USD"), Number.MAX_SAFE_INTEGER);
  for (const value of ["0", "1e2", "1,000.00", "-20", "0.001", "90071992547409.92"]) {
    assert.equal(parseWithdrawalAmount(value, "USD"), null, value);
  }
});

test("fee review uses the configured quote and rejects mismatched or inconsistent amounts", async () => {
  const serverQuote = { ...quote, available_balance_minor: 25000, minimum_amount_minor: 1500 };
  const checks = client([result(serverQuote), result({ ...serverQuote, payout_amount_minor: 1 })]);
  assert.deepEqual(await quoteWalletWithdrawal(checks, "USD", 10000), quote);
  await assert.rejects(quoteWalletWithdrawal(checks, "USD", 10000), /not confirmed/);
  assert.deepEqual(checks.calls[0], ["quote_my_creator_wallet_withdrawal", { p_currency_code: "USD", p_amount_minor: 10000 }]);
  const disabled = { blocker: "wallet_withdrawals_unavailable", currencies: [] };
  assert.deepEqual(await getWalletWithdrawalReadiness(client([result(disabled)])), disabled);
  await assert.rejects(getWalletWithdrawalReadiness(client([result({ ...disabled, currencies: [{ currency_code: "USD", minimum_amount_minor: 1500 }] })])), /not confirmed/);
});

test("reservation recovery reads the same receipt before retrying and uses only the confirmed quote ID", async () => {
  const checks = client([transport, result(null), result(null), result(record)]);
  const stored = readWithdrawalAttempt(JSON.stringify(reserve));
  assert.deepEqual(stored, reserve);
  assert.equal(await commitWalletWithdrawal(checks, stored, false), null);
  assert.deepEqual(await commitWalletWithdrawal(checks, stored, true), record);
  const write = ["request_my_creator_wallet_withdrawal", { p_quote_id: quoteId, p_request_id: requestId }];
  const read = ["get_my_creator_wallet_withdrawal_receipt", { p_request_id: requestId }];
  assert.deepEqual(checks.calls, [write, read, read, write]);
  await assert.rejects(commitWalletWithdrawal(client([result({ ...record, payout_state: "not_started", request_id: withdrawalId })]), reserve, true), /not confirmed/);
});

test("cancellation reconciles a committed cancellation without a second write and rejects processing rows", async () => {
  const checks = client([transport, transport, result(cancelled)]);
  assert.deepEqual(readWithdrawalAttempt(JSON.stringify(cancel)), cancel);
  await assert.rejects(commitWalletWithdrawal(checks, cancel, false));
  assert.equal((await commitWalletWithdrawal(checks, cancel, true)).status, "cancelled");
  assert.equal(checks.calls.filter(([name]) => name === "cancel_my_creator_wallet_withdrawal").length, 1);
  const processing = { ...record, payout_state: "processing" };
  assert.equal(await getCancellableWithdrawal(client([result(processing)]), withdrawalId), null);
  const alreadyProcessing = client([result(processing)]);
  assert.equal((await commitWalletWithdrawal(alreadyProcessing, cancel, true)).payout_state, "processing");
  assert.equal(alreadyProcessing.calls.length, 1);
});
