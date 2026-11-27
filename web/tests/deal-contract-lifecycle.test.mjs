import assert from "node:assert/strict";
import { test } from "node:test";
import {
  contractActionKey,
  contractConsentKey,
  DealContractLifecycleError,
  getDealContractLifecycleStatus,
  markCreatorDealContractReviewed,
  sendDealContractForCreatorReview,
  signCurrentDealContract,
  startSignedDeal,
} from "../src/lib/supabase/deal-contract-lifecycle.ts";
import { createOwnerRpcClient, OWNER_ID } from "./helpers/mock-owner-rpc.mjs";

const dealId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const requestId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const hash = "a".repeat(64);

test("an interrupted agreement action can only retry against its original enabled version and policy", () => {
  const terms = status({ lifecycle_enabled: true, can_send: true, can_sign: true, can_review: true,
    signing_policy_version: "fixture-policy", terms_sha256: hash, legal_template_sha256: hash,
    consent_statement_sha256: hash, consent_statement: "Fixture consent", signature_kind: "typed_name" });
  assert.equal(contractActionKey(terms, "send"), contractConsentKey(terms));
  assert.equal(contractActionKey(terms, "sign"), contractConsentKey(terms));
  assert.equal(contractActionKey({ ...terms, can_sign: false }, "sign"), null);
  assert.notEqual(contractActionKey({ ...terms, consent_statement_sha256: "b".repeat(64) }, "sign"), contractActionKey(terms, "sign"));
  assert.notEqual(contractActionKey({ ...terms, contract_version: 4 }, "review"), contractActionKey(terms, "review"));
  assert.equal(contractActionKey(terms, "start"), null);
});

function status(overrides = {}) {
  return {
    deal_id: dealId, contract_version: 3, contract_state: "draft_generated",
    deal_stage: "contract_pending", lifecycle_enabled: false,
    blocker_code: "legal_approval_required", can_send: false,
    can_review: false, can_sign: false, can_start: false,
    commercial_terms: { flat_pay_minor: 12500, currency_code: "USD" },
    legal_template_version: null, legal_template: null,
    legal_template_sha256: null, signing_policy_version: null,
    consent_statement: null, consent_statement_sha256: null,
    signature_kind: null, retention_policy_version: null, terms_sha256: hash,
    ...overrides,
  };
}

function client(response, error = null) {
  return createOwnerRpcClient(() => error ? { error } : { data: response });
}

function result(overrides = {}) {
  return {
    deal_id: dealId, contract_version: 3, contract_state: "sent",
    deal_stage: "contract_pending", policy_version: "policy-v1", ...overrides,
  };
}

test("agreement consent belongs to one deal version and the complete signing evidence", () => {
  const signable = status({
    can_sign: true, signing_policy_version: "policy-v1", signature_kind: "typed_name",
    legal_template_sha256: "b".repeat(64), consent_statement_sha256: "c".repeat(64),
    consent_statement: "I agree to sign these terms.",
  });
  const acceptedKey = contractConsentKey(signable);
  assert.ok(acceptedKey);
  assert.equal(contractConsentKey({ ...signable, deal_stage: "signed_pre_start" }), acceptedKey);
  for (const changed of [
    { deal_id: OWNER_ID }, { contract_version: 4 }, { signing_policy_version: "policy-v2" },
    { terms_sha256: "d".repeat(64) }, { legal_template_sha256: "d".repeat(64) },
    { consent_statement_sha256: "d".repeat(64) }, { signature_kind: "initials" },
  ]) {
    assert.notEqual(contractConsentKey({ ...signable, ...changed }), acceptedKey);
  }
  assert.equal(contractConsentKey({ ...signable, consent_statement_sha256: null }), null);
});

test("lifecycle status validates server state and fails closed on malformed rows", async () => {
  const db = client([status()]);
  const loaded = await getDealContractLifecycleStatus(db.client, OWNER_ID, dealId.toUpperCase());
  assert.equal(loaded.blocker_code, "legal_approval_required");
  assert.equal(loaded.can_send, false);
  assert.deepEqual({ name: db.calls[0].name, args: db.calls[0].args }, {
    name: "get_deal_contract_lifecycle_status",
    args: {
    p_deal_id: dealId,
  } });
  await assert.rejects(getDealContractLifecycleStatus(db.client, OWNER_ID, "bad"), (error) =>
    error instanceof DealContractLifecycleError && error.code === "invalid_request");
  await assert.rejects(getDealContractLifecycleStatus(client([status({
    can_send: null,
  })]).client, OWNER_ID, dealId), (error) => error instanceof DealContractLifecycleError
    && error.code === "retryable");
  await assert.rejects(getDealContractLifecycleStatus(client([status({
    terms_sha256: "bad",
  })]).client, OWNER_ID, dealId), (error) => error instanceof DealContractLifecycleError
    && error.code === "retryable");
});

test("Brand send passes exact version, policy, hash, and stable idempotency key", async () => {
  const db = client([result()]);
  const sent = await sendDealContractForCreatorReview(db.client, {
    expectedUserId: OWNER_ID,
    dealId, expectedVersion: 3, policyVersion: "policy-v1",
    termsSha256: hash, signatureKind: "typed_name", signatureValue: "Brand Name",
    consentAccepted: true, requestId,
  });
  assert.equal(sent.contract_state, "sent");
  assert.deepEqual({ name: db.calls[0].name, args: db.calls[0].args }, {
    name: "send_and_sign_deal_contract_for_creator_review",
    args: {
    p_deal_id: dealId, p_expected_contract_version: 3,
    p_expected_policy_version: "policy-v1", p_expected_terms_sha256: hash,
    p_signature_kind: "typed_name", p_signature_value: "Brand Name",
    p_consent_accepted: true,
    p_request_id: requestId,
  } });
  await assert.rejects(sendDealContractForCreatorReview(db.client, {
    expectedUserId: OWNER_ID,
    dealId, expectedVersion: 0, policyVersion: "policy-v1",
    termsSha256: hash, signatureKind: "typed_name", signatureValue: "Brand Name",
    consentAccepted: true, requestId,
  }), (error) => error instanceof DealContractLifecycleError
    && error.code === "invalid_request");
  assert.equal(db.calls.length, 1);
});

test("review and start transitions send the expected version and stage", async () => {
  const reviewed = client([result({ contract_state: "creator_review" })]);
  await markCreatorDealContractReviewed(reviewed.client, {
    expectedUserId: OWNER_ID,
    dealId, expectedVersion: 3, policyVersion: "policy-v1", requestId,
  });
  assert.deepEqual({ name: reviewed.calls[0].name, args: reviewed.calls[0].args }, {
    name: "mark_creator_deal_contract_reviewed",
    args: {
    p_deal_id: dealId, p_expected_contract_version: 3,
    p_expected_policy_version: "policy-v1", p_request_id: requestId,
  } });
  const started = client([result({
    contract_state: "signed", deal_stage: "in_progress",
  })]);
  await startSignedDeal(started.client, {
    expectedUserId: OWNER_ID,
    dealId, expectedVersion: 3, policyVersion: "policy-v1", requestId,
  });
  assert.deepEqual({ name: started.calls[0].name, args: started.calls[0].args }, {
    name: "start_signed_deal",
    args: {
    p_deal_id: dealId, p_expected_contract_version: 3,
    p_expected_policy_version: "policy-v1",
    p_expected_stage: "signed_pre_start", p_request_id: requestId,
  } });
});

test("signature requires consent and sends trimmed evidence bound to both hashes", async () => {
  const db = client([result({
    contract_state: "signed", deal_stage: "signed_pre_start",
    signed_at: "2026-10-17T18:00:00Z", terms_sha256: hash,
  })]);
  const input = {
    dealId, expectedVersion: 3, policyVersion: "policy-v1",
    termsSha256: hash, templateSha256: "b".repeat(64),
    signatureKind: "typed_name", signatureValue: "  Creator Name  ",
    consentAccepted: true, requestId,
  };
  await signCurrentDealContract(db.client, { ...input, expectedUserId: OWNER_ID });
  assert.deepEqual({ name: db.calls[0].name, args: db.calls[0].args }, {
    name: "sign_current_deal_contract",
    args: {
    p_deal_id: dealId, p_expected_contract_version: 3,
    p_expected_policy_version: "policy-v1", p_expected_terms_sha256: hash,
    p_expected_template_sha256: "b".repeat(64), p_signature_kind: "typed_name",
    p_signature_value: "Creator Name", p_consent_accepted: true,
    p_request_id: requestId,
  } });
  await assert.rejects(signCurrentDealContract(client([]).client, {
    ...input, expectedUserId: OWNER_ID, consentAccepted: false,
  }), (error) => error instanceof DealContractLifecycleError
    && error.code === "invalid_request");
});

test("a lost agreement response uses the exact owner-scoped receipt for each action", async () => {
  const input = {
    expectedUserId: OWNER_ID, dealId, expectedVersion: 3, policyVersion: "policy-v1", requestId,
  };
  const signature = {
    termsSha256: hash, signatureKind: "typed_name", signatureValue: "  Fixture Signer  ",
    consentAccepted: true,
  };
  for (const [operation, action, payload] of [
    ["send", sendDealContractForCreatorReview, { ...input, ...signature }],
    ["review", markCreatorDealContractReviewed, input],
    ["sign", signCurrentDealContract, { ...input, ...signature, templateSha256: "b".repeat(64) }],
    ["start", startSignedDeal, input],
  ]) {
    const db = createOwnerRpcClient(({ name }) => name === "get_my_deal_contract_lifecycle_receipt"
      ? { data: true } : { error: { code: "57014", message: "connection dropped" } });
    assert.equal(await action(db.client, payload), "confirmed_by_receipt");
    assert.equal(db.calls.length, 2);
    const [{ args }, receipt] = db.calls;
    const { p_expected_stage: _expectedStage, ...expected } = args;
    assert.deepEqual(receipt, {
      name: "get_my_deal_contract_lifecycle_receipt",
      args: { ...expected, p_operation: operation },
      token: db.token,
    });
  }
});

test("missing or wrong receipts and switched owners cannot acknowledge an agreement action", async () => {
  const input = {
    expectedUserId: OWNER_ID, dealId, expectedVersion: 3, policyVersion: "policy-v1", requestId,
  };
  for (const response of [
    { data: false },
    { data: "true" },
    { error: { code: "PGRST202", status: 404, message: "receipt is not installed" } },
  ]) {
    const db = createOwnerRpcClient(({ name }) => name === "get_my_deal_contract_lifecycle_receipt"
      ? response : { data: [result({ policy_version: "older-policy" })] });
    await assert.rejects(markCreatorDealContractReviewed(db.client, input), { code: "retryable" });
    assert.equal(db.calls.length, 2);
  }
  const db = createOwnerRpcClient(({ name }) => {
    if (name !== "get_my_deal_contract_lifecycle_receipt") return { data: [] };
    db.setUserId("88888888-8888-4888-8888-888888888888");
    return { data: true };
  });
  await assert.rejects(markCreatorDealContractReviewed(db.client, input), { code: "unavailable" });
});

test("gate and stale errors use safe client messages", async () => {
  await assert.rejects(sendDealContractForCreatorReview(client(null, {
    code: "55000", message: "contract_lifecycle_legal_approval_required",
  }).client, {
    expectedUserId: OWNER_ID,
    dealId, expectedVersion: 3, policyVersion: "policy-v1",
    termsSha256: hash, signatureKind: "typed_name", signatureValue: "Brand Name",
    consentAccepted: true, requestId,
  }), (error) => error instanceof DealContractLifecycleError
    && error.code === "legal_approval_required");
  await assert.rejects(markCreatorDealContractReviewed(client(null, {
    code: "40001", message: "deal_contract_version_changed",
  }).client, {
    expectedUserId: OWNER_ID,
    dealId, expectedVersion: 3, policyVersion: "policy-v1", requestId,
  }), (error) => error instanceof DealContractLifecycleError
    && error.code === "stale");
  await assert.rejects(markCreatorDealContractReviewed(client(null, {
    code: "55000", message: "contract_lifecycle_transition_unavailable",
  }).client, {
    expectedUserId: OWNER_ID, dealId, expectedVersion: 3, policyVersion: "policy-v1", requestId,
  }), (error) => error instanceof DealContractLifecycleError && error.code === "stale");
  await assert.rejects(markCreatorDealContractReviewed(client(null, {
    code: "57014", message: "connection dropped",
  }).client, {
    expectedUserId: OWNER_ID, dealId, expectedVersion: 3, policyVersion: "policy-v1", requestId,
  }), (error) => error instanceof DealContractLifecycleError && error.code === "retryable");
});

test("agreement action uses the verified owner token and drops switched-owner results", async () => {
  const otherOwner = "88888888-8888-4888-8888-888888888888";
  let db;
  db = createOwnerRpcClient(() => {
    db.setUserId(otherOwner);
    return { data: [result()] };
  });
  await assert.rejects(sendDealContractForCreatorReview(db.client, {
    expectedUserId: OWNER_ID, dealId, expectedVersion: 3,
    policyVersion: "policy-v1", termsSha256: hash,
    signatureKind: "typed_name", signatureValue: "Brand Name",
    consentAccepted: true, requestId,
  }), (error) => error instanceof DealContractLifecycleError
    && error.code === "unavailable");
  assert.equal(db.calls[0].token, db.token);
});

