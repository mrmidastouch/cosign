import assert from "node:assert/strict";
import { test } from "node:test";
import {
  collectStripeTestPaymentIntent, stripeTestPaymentCollectionPreviewEnabled,
  approveDealCompletion, createDealPaymentObligation, getDealPaymentPreflight,
  listDealPaymentCycles, listDealPaymentCycleWork, isPaymentCycleReadyForTestCheckout, markDealCompletion, recordBrandPaymentSubmission,
  recordBrandPaymentSubmissionCancellation,
} from "../src/lib/supabase/deal-payments.ts";

const dealId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const obligationId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const requestId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const testPaymentIntentId = "pi_cosignTest123";

function collectionSession(overrides = {}) {
  return {
    ok: true,
    mode: "test",
    obligation_id: obligationId,
    payment_intent_id: testPaymentIntentId,
    quote_id: "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
    status: "requires_payment_method",
    amount_minor: 12500,
    cosign_fee_minor: 500,
    stripe_processing_fee_minor: 400,
    brand_total_minor: 13400,
    fee_schedule_reference: "test-schedule-v1",
    currency_code: "USD",
    client_secret: `${testPaymentIntentId}_secret_safeTestToken123`,
    publishable_key: "pk_test_cosignPublic123",
    ...overrides,
  };
}

async function withStripeCollectionPreview(callback) {
  const names = [
    "NEXT_PUBLIC_COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW",
    "NEXT_PUBLIC_COSIGN_BACKEND_ENV",
    "NEXT_PUBLIC_SUPABASE_URL",
  ];
  const previous = new Map(names.map((name) => [name, process.env[name]]));
  process.env.NEXT_PUBLIC_COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW = "true";
  process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "staging";
  process.env.NEXT_PUBLIC_SUPABASE_URL = "https://uezrfdruqotvwzlzglqi.supabase.co";
  try { return await callback(); }
  finally {
    for (const [name, value] of previous) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
  }
}

function client(data, error = null) {
  const calls = [];
  return { calls, rpc: async (...args) => { calls.push(args); return { data, error }; } };
}

function preflight(overrides = {}) {
  return {
    deal_id: dealId,
    contract_version: 3,
    amount_minor: 12500,
    currency_code: "USD",
    obligation_id: null,
    funding_status: null,
    submission_status: null,
    payment_version: null,
    can_create_obligation: true,
    reason_code: null,
    ...overrides,
  };
}

function obligation(overrides = {}) {
  return {
    obligation_id: obligationId,
    deal_id: dealId,
    contract_version: 3,
    amount_minor: 12500,
    currency_code: "USD",
    funding_status: "not_received",
    submission_status: "not_reported",
    payment_version: 1,
    ...overrides,
  };
}

function paymentCycles(count, schedule = "weekly") {
  const firstDueDate = new Date("2026-01-05T00:00:00.000Z");
  return Array.from({ length: count }, (_, index) => {
    const sequence = index + 1;
    const dueDate = new Date(firstDueDate);
    dueDate.setUTCDate(dueDate.getUTCDate() + index * 7);
    return {
      deal_id: dealId,
      contract_version: 3,
      installment_sequence: sequence,
      installment_count: count,
      payment_schedule: schedule,
      due_on: schedule === "on_completion" ? null : dueDate.toISOString().slice(0, 10),
      amount_minor: 100,
      currency_code: "USD",
      contract_total_amount_minor: count * 100,
      obligation_id: null,
      funding_status: null,
      submission_status: null,
      payment_version: null,
      deliverable_count: 1,
      approved_deliverable_count: 0,
      cycle_state: "scheduled",
    };
  });
}

test("payment schedule reader accepts 52 cycles and rejects oversized responses", async () => {
  assert.equal((await listDealPaymentCycles(client(paymentCycles(2)), dealId)).length, 2);

  const supported = await listDealPaymentCycles(client(paymentCycles(52)), dealId);
  assert.equal(supported.length, 52);

  await assert.rejects(
    listDealPaymentCycles(client(paymentCycles(53)), dealId),
    /could not be confirmed/,
  );

  assert.equal((await listDealPaymentCycles(
    client(paymentCycles(1, "on_completion")), dealId,
  )).length, 1);
  await assert.rejects(
    listDealPaymentCycles(client(paymentCycles(2, "on_completion")), dealId),
    /could not be confirmed/,
  );
  await assert.rejects(
    listDealPaymentCycles(client(paymentCycles(1)), dealId),
    /could not be confirmed/,
  );
});

test("installment work must match the entire validated schedule", async () => {
  const cycles = paymentCycles(2);
  const rows = cycles.map((cycle) => ({
    deal_id: dealId, contract_version: cycle.contract_version,
    installment_sequence: cycle.installment_sequence, amount_minor: cycle.amount_minor,
    currency_code: cycle.currency_code, due_on: cycle.due_on, work_titles: ["Video"],
  }));
  const rpc = client(rows.toReversed());
  assert.deepEqual(await listDealPaymentCycleWork(rpc, dealId, cycles), rows);
  assert.deepEqual(rpc.calls[0], ["list_my_deal_payment_cycle_work", {
    p_deal_id: dealId, p_contract_version: 3,
  }]);
  for (const invalid of [rows.slice(0, 1), [rows[0], rows[0]],
    [rows[0], { ...rows[1], amount_minor: 101 }],
    [rows[0], { ...rows[1], due_on: "2026-01-13" }],
    [rows[0], { ...rows[1], work_titles: [] }],
    [rows[0], { ...rows[1], work_titles: ["  "] }],
    [rows[0], { ...rows[1], deal_id: obligationId }]]) {
    await assert.rejects(listDealPaymentCycleWork(client(invalid), dealId, cycles), /could not be confirmed/);
  }
});

test("test checkout requires a verified matching payable cycle and installment work", () => {
  const cycle = { ...paymentCycles(2)[0], obligation_id: obligationId, cycle_state: "payment_due" };
  const cycles = [cycle, paymentCycles(2)[1]];
  const work = [{ work_titles: ["Video"] }, { work_titles: ["Caption"] }];
  const details = preflight({ obligation_id: obligationId, amount_minor: 100 });
  assert.equal(isPaymentCycleReadyForTestCheckout(cycles, work, details), true);
  assert.equal(isPaymentCycleReadyForTestCheckout(null, null, details), false);
  assert.equal(isPaymentCycleReadyForTestCheckout([], null, details), false);
  assert.equal(isPaymentCycleReadyForTestCheckout(cycles, null, details), false);
  assert.equal(isPaymentCycleReadyForTestCheckout(cycles, work, { ...details, amount_minor: 101 }), false);
  assert.equal(isPaymentCycleReadyForTestCheckout(cycles, work, { ...details, contract_version: 4 }), false);
  assert.equal(isPaymentCycleReadyForTestCheckout(cycles, work, { ...details, obligation_id: requestId }), false);
  assert.equal(isPaymentCycleReadyForTestCheckout([{ ...cycle, cycle_state: "paid" }], null, details), false);
  const single = { ...cycle, installment_count: 1, payment_schedule: "on_completion", due_on: null };
  assert.equal(isPaymentCycleReadyForTestCheckout([single], null, details), true);
});

test("preflight reads the authorized server result and validates its shape", async () => {
  const rpc = client([preflight()]);
  const result = await getDealPaymentPreflight(rpc, dealId.toUpperCase());
  assert.equal(result.amount_minor, 12500);
  assert.equal(rpc.calls[0][0], "get_deal_payment_preflight");
  assert.deepEqual(rpc.calls[0][1], { p_deal_id: dealId });

  await assert.rejects(getDealPaymentPreflight(client([preflight({ amount_minor: 0 })]), dealId),
    /not confirmed/);
  await assert.rejects(getDealPaymentPreflight(client([preflight({
    amount_minor: null,
  })]), dealId), /not confirmed/);
  await assert.rejects(getDealPaymentPreflight(client([preflight({
    amount_minor: null, currency_code: null, can_create_obligation: false,
    reason_code: null,
  })]), dealId), /not confirmed/);
  await assert.rejects(getDealPaymentPreflight(client([preflight({
    obligation_id: obligationId,
  })]), dealId), /not confirmed/);
  await assert.rejects(getDealPaymentPreflight(client([preflight({
    reason_code: "unknown_payment_state",
  })]), dealId), /not confirmed/);
  assert.equal((await getDealPaymentPreflight(client([preflight({
    amount_minor: null, currency_code: null, can_create_obligation: false,
    reason_code: "unsupported_contract_payment_terms",
  })]), dealId)).reason_code, "unsupported_contract_payment_terms");
  await assert.rejects(getDealPaymentPreflight(client([]), dealId), /not confirmed/);
  await assert.rejects(getDealPaymentPreflight(client(null, new Error("offline")), dealId), /offline/);
  await assert.rejects(getDealPaymentPreflight(client([]), "invalid"), /Invalid deal payment request/);
});

test("Staging collection is separately gated and returns only an exactly bound test session", async () => {
  await withStripeCollectionPreview(async () => {
    assert.equal(stripeTestPaymentCollectionPreviewEnabled(), true);
    const calls = [];
    const response = collectionSession();
    const result = await collectStripeTestPaymentIntent({
      functions: { invoke: async (...args) => { calls.push(args); return { data: response, error: null }; } },
    }, { obligationId, amountMinor: 12500, currencyCode: "USD" });
    assert.equal(result.payment_intent_id, testPaymentIntentId);
    assert.equal(result.client_secret, `${testPaymentIntentId}_secret_safeTestToken123`);
    assert.deepEqual(calls, [["stripe-test-payment-intent", {
      body: { obligation_id: obligationId, action: "collect" },
    }]]);

    for (const invalid of [
      collectionSession({ client_secret: "pi_anotherIntent_secret_wrong" }),
      collectionSession({ publishable_key: "pk_live_cosign123" }),
      collectionSession({ amount_minor: 12501 }),
      collectionSession({ payment_intent_id: "pi_other123" }),
      collectionSession({ unexpected: true }),
    ]) {
      await assert.rejects(collectStripeTestPaymentIntent({
        functions: { invoke: async () => ({ data: invalid, error: null }) },
      }, { obligationId, amountMinor: 12500, currencyCode: "USD" }), /collection_unavailable/);
    }
  });
});

test("collection fails closed outside exact Staging and on provider errors", async () => {
  const names = [
    "NEXT_PUBLIC_COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW",
    "NEXT_PUBLIC_COSIGN_BACKEND_ENV",
    "NEXT_PUBLIC_SUPABASE_URL",
  ];
  const previous = new Map(names.map((name) => [name, process.env[name]]));
  try {
    process.env.NEXT_PUBLIC_COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW = "true";
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "production";
    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://uezrfdruqotvwzlzglqi.supabase.co";
    let invoked = false;
    await assert.rejects(collectStripeTestPaymentIntent({
      functions: { invoke: async () => { invoked = true; return { data: collectionSession(), error: null }; } },
    }, { obligationId, amountMinor: 12500, currencyCode: "USD" }), /collection_unavailable/);
    assert.equal(invoked, false);

    await withStripeCollectionPreview(async () => {
      await assert.rejects(collectStripeTestPaymentIntent({
        functions: { invoke: async () => ({ data: null, error: new Error("provider unavailable") }) },
      }, { obligationId, amountMinor: 12500, currencyCode: "USD" }), /collection_unavailable/);
    });
  } finally {
    for (const [name, value] of previous) {
      if (value === undefined) delete process.env[name];
      else process.env[name] = value;
    }
  }
});

test("creates an obligation from contract version only, without accepting a client amount", async () => {
  const rpc = client([obligation()]);
  const result = await createDealPaymentObligation(rpc, {
    dealId: dealId.toUpperCase(), expectedContractVersion: 3, requestId: requestId.toUpperCase(),
  });
  assert.equal(result.amount_minor, 12500);
  assert.equal(rpc.calls[0][0], "create_deal_payment_obligation");
  assert.deepEqual(rpc.calls[0][1], {
    p_deal_id: dealId, p_expected_contract_version: 3, p_request_id: requestId,
  });
  await assert.rejects(createDealPaymentObligation(client([obligation({ amount_minor: 0 })]), {
    dealId, expectedContractVersion: 3, requestId,
  }), /not confirmed/);
  await assert.rejects(createDealPaymentObligation(client([]), {
    dealId, expectedContractVersion: 0, requestId,
  }), /Invalid deal payment request/);
});

test("completion requests use the expected stage and verify supported or blocked outcomes", async () => {
  const mark = client([{
    deal_id: dealId, resulting_stage: "creator_marked_complete",
    current_stage: "creator_marked_complete", contract_version: 3,
  }]);
  const marked = await markDealCompletion(mark, { dealId, requestId });
  assert.equal(marked.resulting_stage, "creator_marked_complete");
  assert.deepEqual(mark.calls[0], ["mark_deal_completion", {
    p_deal_id: dealId, p_expected_stage: "in_progress", p_request_id: requestId,
  }]);
  const retriedMark = await markDealCompletion(client([{
    deal_id: dealId, resulting_stage: "creator_marked_complete",
    current_stage: "brand_dispute", contract_version: 3,
  }]), { dealId, requestId });
  assert.equal(retriedMark.current_stage, "brand_dispute");

  const approve = client([{
    deal_id: dealId, resulting_stage: "payment_due", current_stage: "payment_in_progress",
    contract_version: 3, obligation_id: obligationId, payment_blocker: null,
  }]);
  const approved = await approveDealCompletion(approve, { dealId, requestId });
  assert.equal(approved.obligation_id, obligationId);
  assert.equal(approved.current_stage, "payment_in_progress");
  assert.equal(approve.calls[0][1].p_expected_stage, "creator_marked_complete");

  const unsupported = await approveDealCompletion(client([{
    deal_id: dealId, resulting_stage: "approved", current_stage: "approved",
    contract_version: 3, obligation_id: null,
    payment_blocker: "unsupported_contract_payment_terms",
  }]), { dealId, requestId });
  assert.equal(unsupported.payment_blocker, "unsupported_contract_payment_terms");

  await assert.rejects(markDealCompletion(client([{
    deal_id: dealId, resulting_stage: "payment_due",
    current_stage: "payment_due", contract_version: 3,
  }]), { dealId, requestId }), /not confirmed/);
  await assert.rejects(approveDealCompletion(client([{
    deal_id: dealId, resulting_stage: "payment_due", current_stage: "payment_due",
    contract_version: 3, obligation_id: null, payment_blocker: null,
  }]), { dealId, requestId }), /not confirmed/);
});

test("a retry preserves the saved Brand report result even if provider funding advanced", async () => {
  const sentRetry = client([{
    obligation_id: obligationId, deal_id: dealId,
    funding_status: "cleared", submission_status: "brand_reported_sent",
    payment_version: 4, brand_submitted_at: "2026-10-17T13:00:00.000Z",
  }]);
  const sent = await recordBrandPaymentSubmission(sentRetry, {
    dealId, expectedVersion: 1, requestId,
  });
  assert.equal(sent.funding_status, "cleared");
  assert.equal(sentRetry.calls[0][0], "record_brand_payment_submission");
  assert.equal(sentRetry.calls[0][1].p_expected_version, 1);

  const cancellationRetry = client([{
    obligation_id: obligationId, deal_id: dealId,
    funding_status: "returned", submission_status: "brand_reported_cancelled",
    payment_version: 5, brand_submission_cancelled_at: "2026-10-17T13:00:00.000Z",
  }]);
  const canceledReport = await recordBrandPaymentSubmissionCancellation(cancellationRetry, {
    dealId, expectedVersion: 2, requestId,
  });
  assert.equal(canceledReport.funding_status, "returned");
  assert.equal(cancellationRetry.calls[0][0], "record_brand_payment_submission_cancellation");
  await assert.rejects(recordBrandPaymentSubmission(client([{
    ...obligation(), submission_status: "brand_reported_cancelled",
    brand_submitted_at: "2026-10-17T13:00:00.000Z",
  }]), { dealId, expectedVersion: 1, requestId }), /not confirmed/);
  await assert.rejects(recordBrandPaymentSubmission(client([{
    obligation_id: obligationId, deal_id: dealId,
    funding_status: "not_received", submission_status: "brand_reported_sent",
    payment_version: 2, brand_submitted_at: "0",
  }]), { dealId, expectedVersion: 1, requestId }), /not confirmed/);
  await assert.rejects(recordBrandPaymentSubmissionCancellation(client([{
    obligation_id: obligationId, deal_id: dealId,
    funding_status: "not_received", submission_status: "brand_reported_cancelled",
    payment_version: 2, brand_submission_cancelled_at: "2026-02-30T12:00:00Z",
  }]), { dealId, expectedVersion: 1, requestId }), /not confirmed/);
});
