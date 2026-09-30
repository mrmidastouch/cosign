import assert from "node:assert/strict";
import test from "node:test";
import {
  assessWithdrawalRequest,
  creatorPaymentStageFromEvidence,
} from "../src/lib/payments/policy.ts";
import { parsePaymentStatus, presentPaymentStatus } from "../src/lib/payments/presentation.ts";

const usd = (amountMinor) => ({ amountMinor, currencyCode: "USD" });
const evidence = (brandSubmittedAt, processorFundsReceivedAt = null, processorClearedAt = null) => ({
  brandSubmittedAt,
  processorFundsReceivedAt,
  processorClearedAt,
});

test("Creator payment status does not imply funding when the Brand submits", () => {
  assert.equal(creatorPaymentStageFromEvidence(evidence(null)), "not_submitted");
  assert.equal(creatorPaymentStageFromEvidence(evidence("2026-09-01T12:00:00Z")), "awaiting_funding");
});

test("pending requires processor-confirmed receipt and available requires clearing", () => {
  const submittedAt = "2026-09-01T12:00:00Z";
  const receivedAt = "2026-09-01T12:05:00Z";
  assert.equal(creatorPaymentStageFromEvidence(evidence(submittedAt, receivedAt)), "pending");
  assert.equal(creatorPaymentStageFromEvidence(
    evidence(submittedAt, receivedAt, "2026-09-03T09:00:00Z")), "available");
});

test("inconsistent provider evidence fails closed", () => {
  assert.throws(() => creatorPaymentStageFromEvidence(null), /evidence is unavailable/);
  assert.throws(() => creatorPaymentStageFromEvidence(
    evidence(null, "2026-09-01T12:05:00Z")), /cannot precede Brand submission/);
  assert.throws(() => creatorPaymentStageFromEvidence(
    evidence("2026-09-01T12:00:00Z", null, "2026-09-03T09:00:00Z")),
  /cannot clear before the processor confirms receipt/);
  assert.throws(() => creatorPaymentStageFromEvidence(
    evidence("not-a-timestamp")), /invalid timestamp/);
  assert.throws(() => creatorPaymentStageFromEvidence(
    evidence("5")), /invalid timestamp/);
  assert.throws(() => creatorPaymentStageFromEvidence(
    evidence("2026-09-01T12:00:00Z", "2026-09-01T11:59:00Z")),
  /cannot precede Brand submission/);
  assert.throws(() => creatorPaymentStageFromEvidence(
    evidence("2026-09-01T12:00:00Z", "2026-09-01T12:05:00Z", "2026-09-01T12:04:00Z")),
  /cannot clear before processor receipt/);
});

test("processor timestamps reject impossible dates, clock values, offsets, and precision", () => {
  for (const timestamp of [
    "2026-02-30T12:00:00Z",
    "2026-09-01T24:00:00Z",
    "2026-09-01T12:00:00+24:00",
    "2026-09-01T12:00:00+02:60",
    "2026-09-01T12:00:00.1234567890Z",
  ]) {
    assert.throws(() => creatorPaymentStageFromEvidence(evidence(timestamp)), /invalid timestamp/);
  }
  assert.equal(creatorPaymentStageFromEvidence(evidence("2024-02-29T12:00:00Z")), "awaiting_funding");
});

test("event order honors timezone offsets and sub-millisecond precision", () => {
  assert.throws(() => creatorPaymentStageFromEvidence(evidence(
    "2026-09-01T12:00:00.123456789+02:00",
    "2026-09-01T10:00:00.123456788Z",
  )), /cannot precede Brand submission/);
  assert.equal(creatorPaymentStageFromEvidence(evidence(
    "2026-09-01T12:00:00+02:00",
    "2026-09-01T10:00:00Z",
    "2026-09-01T10:00:00.000000001Z",
  )), "available");
});

test("withdrawals stay unavailable without a configured provider", () => {
  assert.deepEqual(assessWithdrawalRequest({
    amount: usd(2_000), availableBalance: usd(10_000), minimumWithdrawal: usd(1_500),
    processorFee: null, providerConfigured: false,
  }), { allowed: false, reason: "provider_unavailable" });
});

test("withdrawal amount uses injected minimum, permits partial withdrawal, and keeps unknown fee unknown", () => {
  const result = assessWithdrawalRequest({
    amount: usd(2_000), availableBalance: usd(10_000), minimumWithdrawal: usd(1_500),
    processorFee: null, providerConfigured: true,
  });
  assert.deepEqual(result, { allowed: true, amount: usd(2_000), processorFee: null });
});

test("withdrawal accepts the configured minimum exactly and does not subtract a provider fee twice", () => {
  assert.deepEqual(assessWithdrawalRequest({
    amount: usd(1_500), availableBalance: usd(1_500), minimumWithdrawal: usd(1_500),
    processorFee: usd(50), providerConfigured: true,
  }), { allowed: true, amount: usd(1_500), processorFee: usd(50) });
});

test("withdrawal policy enforces minimum, available balance, and matching currency", () => {
  const assess = (amount, availableBalance = usd(10_000), minimumWithdrawal = usd(1_500)) =>
    assessWithdrawalRequest({ amount, availableBalance, minimumWithdrawal,
      processorFee: null, providerConfigured: true });
  assert.deepEqual(assess(usd(1_499)), { allowed: false, reason: "below_minimum" });
  assert.deepEqual(assess(usd(10_001)), { allowed: false, reason: "exceeds_available" });
  assert.deepEqual(assess({ amountMinor: 2_000, currencyCode: "CAD" }),
    { allowed: false, reason: "currency_mismatch" });
  assert.deepEqual(assess(usd(2_000), usd(10_000), usd(1_500)),
    { allowed: true, amount: usd(2_000), processorFee: null });
});

test("withdrawal preflight rejects a fee quoted in a different currency", () => {
  assert.deepEqual(assessWithdrawalRequest({
    amount: usd(2_000), availableBalance: usd(10_000), minimumWithdrawal: usd(1_500),
    processorFee: { amountMinor: 50, currencyCode: "CAD" }, providerConfigured: true,
  }), { allowed: false, reason: "currency_mismatch" });
});

test("withdrawal inputs reject floats, negative amounts, malformed currency, and missing policy", () => {
  const assess = (amount, minimumWithdrawal = usd(1_500)) => assessWithdrawalRequest({
    amount, availableBalance: usd(10_000), minimumWithdrawal,
    processorFee: null, providerConfigured: true,
  });
  assert.deepEqual(assess({ amountMinor: 15.5, currencyCode: "USD" }),
    { allowed: false, reason: "invalid_amount" });
  assert.deepEqual(assess({ amountMinor: -1, currencyCode: "USD" }),
    { allowed: false, reason: "invalid_amount" });
  assert.deepEqual(assess({ amountMinor: 2_000, currencyCode: "usd" }),
    { allowed: false, reason: "invalid_amount" });
  assert.deepEqual(assess(usd(2_000), null),
    { allowed: false, reason: "minimum_not_configured" });
  assert.deepEqual(assessWithdrawalRequest(null),
    { allowed: false, reason: "invalid_amount" });
});

test("each founder-specified payment state has distinct, truthful display copy", () => {
  const statuses = [
    "scheduled", "payment_due", "awaiting_funding", "pending", "available",
    "withdrawal_requested", "withdrawal_processing", "withdrawn",
    "failed_returned_to_brand", "canceled_before_withdrawal", "adjusted", "disputed",
  ];
  for (const status of statuses) {
    const presentation = presentPaymentStatus(status);
    assert.ok(presentation.title);
    assert.ok(presentation.detail);
    assert.ok(["neutral", "positive", "attention"].includes(presentation.tone));
    assert.doesNotMatch(`${presentation.title} ${presentation.detail}`, /\bpaid\b/i);
  }
  assert.match(presentPaymentStatus("awaiting_funding").detail, /not been confirmed/);
  assert.match(presentPaymentStatus("pending").detail, /not available to withdraw yet/);
  assert.match(presentPaymentStatus("available").detail, /Funds have cleared/);
  assert.match(presentPaymentStatus("withdrawn").detail, /confirmed/);
});

test("unknown server payment states fail closed before display", () => {
  for (const value of [undefined, null, 3, "paid", "__proto__", "toString"]) {
    assert.equal(parsePaymentStatus(value), null);
  }
  assert.equal(parsePaymentStatus("awaiting_funding"), "awaiting_funding");
  assert.equal(parsePaymentStatus("available"), "available");
});
