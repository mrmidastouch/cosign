import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { test } from "node:test";
import {
  loadSignedAgreementRecord, parseSignedAgreementTarget, readVerifiedSignedAgreement,
} from "../src/lib/supabase/signed-agreement.ts";

const deal = "4c4b0850-95da-4675-b556-09563939b67b";
const target = parseSignedAgreementTarget(deal, "3");
const timestamp = "2026-11-25T14:10:12.681935+00:00";
const text = "Agreement text\nPayment by milestone.\n\nSecond paragraph.";
const terms = '{"title": "Élodie’s agreement", "items": ["Caption", "Video"], "amount": 12500}';
const consent = "I agree to the exact version shown.";
const sha = (value) => createHash("sha256").update(value).digest("hex");
const signedAgreement = {
  deal_id: deal, contract_version: 3, contract_state: "signed",
  signing_policy_version: "policy-03", legal_template_version: "terms-03",
  legal_template: text, legal_template_sha256: sha(text),
  consent_statement: consent, consent_statement_sha256: sha(consent),
  commercial_terms_json: terms, terms_sha256: sha(terms),
  brand_signature_kind: "initials", brand_signature_value: "ÉG",
  brand_signature_sha256: "a".repeat(64), brand_signed_at: timestamp,
  creator_signature_kind: "typed_name", creator_signature_value: "François Example",
  creator_signature_sha256: "b".repeat(64), creator_signed_at: timestamp,
};

test("the agreement URL pins the exact deal and an in-range version", () => {
  assert.deepEqual(parseSignedAgreementTarget(deal.toUpperCase(), "3"),
    { dealId: deal, contractVersion: 3 });
  for (const version of ["", "0", "03", "3.0", "-1", "1e2", "2147483648", "3?key=4"]) {
    assert.equal(parseSignedAgreementTarget(deal, version), null);
  }
  assert.equal(parseSignedAgreementTarget("outside-the-deal", "3"), null);
});

test("signed and archived copies retain exact legal text, canonical terms, and signer evidence", () => {
  assert.deepEqual(readVerifiedSignedAgreement(signedAgreement, target), signedAgreement);
  const archived = { ...signedAgreement, contract_state: "completed_archive" };
  assert.deepEqual(readVerifiedSignedAgreement(archived, target), archived);
});

test("drafts and mismatched, altered, or incomplete evidence fail closed", () => {
  const invalid = [
    { contract_state: "creator_review" }, { contract_version: 4 },
    { deal_id: "aba4f201-56d0-4e27-aa3e-21b5df2cb05c" },
    { legal_template: text + "\nExtra condition" }, { consent_statement: "New consent" },
    { terms_sha256: sha("{}") }, { commercial_terms_json: "[]", terms_sha256: sha("[]") },
    { brand_signature_value: "[redacted after account deletion]" },
    { creator_signature_kind: "unknown" }, { creator_signed_at: "not-a-date" },
    { creator_signature_sha256: "incomplete" }, { brand_signature_value: "x".repeat(121) },
  ];
  for (const change of invalid) {
    assert.equal(readVerifiedSignedAgreement({ ...signedAgreement, ...change }, target), null,
      Object.keys(change).join(","));
  }
});

test("the same owner-authorized RPC is used for the exact deal, with an unambiguous response", async () => {
  const client = {
    rpc(name, args) {
      assert.equal(name, "get_signed_deal_contract_record");
      assert.deepEqual(args, { p_deal_id: deal });
      return { data: [signedAgreement], error: null };
    },
  };
  assert.deepEqual(await loadSignedAgreementRecord(client, target), { kind: "verified", record: signedAgreement });
  assert.deepEqual(await loadSignedAgreementRecord({
    rpc: () => ({ data: [signedAgreement, signedAgreement], error: null }),
  }, target), { kind: "unavailable" });
});

test("agreement permission denials, unverified records, and transient failures stay distinct", async () => {
  for (const [code, kind] of [["42501", "denied"], ["28000", "denied"], ["55000", "unavailable"], ["57014", "retry"]]) {
    assert.deepEqual(await loadSignedAgreementRecord({
      rpc: () => ({ data: null, error: { code, message: "private server detail" } }),
    }, target), { kind });
  }
  assert.deepEqual(await loadSignedAgreementRecord({
    rpc: () => { throw new Error("interrupted"); },
  }, target), { kind: "retry" });
});
