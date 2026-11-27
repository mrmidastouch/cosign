import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const contract = read("../src/components/deals/creator-deal-contract-panel.tsx");
const contractCss = read("../src/components/deals/creator-deal-contract-panel.module.css");
const payment = read("../src/components/deals/deal-payment-status-panel.tsx");
const paymentCss = read("../src/components/deals/deal-payment-status-panel.module.css");

test("contract status failures remain visible with a retry path", () => {
  assert.match(contract, /if \(!visible && !failure && !\(loading && \(busy \|\| stage === "signed_pre_start"\)\)\) return null/);
  assert.match(contract, /aria-label="Refresh contract status"/);
  assert.match(contract, /setFailure\(confirmedMessage \?\? "Contract status is unavailable\."\)/);
});

test("agreement retries keep the original request until confirmation or a change blocks the action", () => {
  assert.match(contract, /if \(confirmedMessage\) setStatus\(null\)/);
  assert.match(contract, /await markCreatorDealContractReviewed\(client, \{[\s\S]*?setPendingAction\(null\);\s*await refresh\("Review recorded\./);
  assert.match(contract, /await signCurrentDealContract\(client, \{[\s\S]*?setPendingAction\(null\);\s*setSignature\(""\);\s*setAcceptedConsentKey\(null\);\s*await refresh\("Signature recorded\./);
  assert.match(contract, /contractActionKey\(current, action\) !== attemptedKey[\s\S]*?We couldn’t confirm your request/);
  assert.match(contract, /pendingAction\?\.action === "sign" && pendingAction\.key === consentKey/);
  assert.match(contract, /id="deal-contract-signature"[\s\S]*?disabled=\{loading \|\| busy \|\| pendingSignature \|\| !installmentTermsReady\}/);
  assert.match(contract, /cause\.code !== "retryable"\) \{\s*setPendingAction\(null\);\s*setAcceptedConsentKey\(null\);/);
  assert.match(contract, /onStageChange\(result\.deal_stage\)/);
});

test("Creator contract review, signing, and start use a synchronous single-action guard", () => {
  assert.match(contract, /const actionInFlight = useRef<"review" \| "sign" \| "start" \| null>\(null\)/);
  for (const [name, action] of [
    ["markReviewed", "review"], ["sign", "sign"], ["start", "start"],
  ]) {
    const body = contract.match(new RegExp(`async function ${name}\\(\\)[\\s\\S]*?\\n  \\}`))?.[0] ?? "";
    assert.match(body, /busy \|\| actionInFlight\.current\) return;/,
      `${name} still respects the rendered busy state and synchronously rejects a duplicate`);
    assert.match(body, new RegExp(`actionInFlight\\.current = "${action}";`));
    assert.match(body, /finally \{\s*actionInFlight\.current = null;\s*setBusy\(false\);\s*\}/);
  }
  for (const pending of ["pendingReview", "pendingSignature", "pendingStart"]) {
    assert.ok(contract.includes(`const requestId = ${pending} ? pendingAction.requestId : crypto.randomUUID();`));
  }
});

test("signed agreement terms and document stay available as a read-only reference", () => {
  assert.match(contract,
    /status\?\.contract_state === "signed" \|\| status\?\.contract_state === "completed_archive"[\s\S]*?<AgreementTerms status=\{status\} work=\{work\} waiting=\{loading\} \/>[\s\S]*?<details className=\{styles\.document\}>[\s\S]*?<summary>Read signed agreement<\/summary>/);
  const agreementTerms = contract.match(/function AgreementTerms\([\s\S]*?\n\}\n\nfunction agreementInstallments/)?.[0] ?? "";
  assert.match(agreementTerms, /\["Payment schedule", paymentSchedule\(status\) \?\? "See agreement"\]/);
});

test("Creator can read the frozen additional terms before granting consent", () => {
  assert.match(contract, /const additionalTerms = term\(draftTerms, "additional_terms"\);/);
  assert.match(contract, /if \(additionalTerms\) rows\.push\(\["Additional terms", additionalTerms\]\);/);
  assert.match(contract, /status\?\.contract_state === "creator_review"[\s\S]*?<AgreementTerms status=\{status\} work=\{work\} waiting=\{loading\} \/>[\s\S]*?checked=\{consentAccepted\}/);
  assert.match(contract, /disabled=\{loading \|\| busy \|\| !signature\.trim\(\) \|\| !consentAccepted \|\| !installmentTermsReady\}/);
});

test("contract blockers name the action that is paused by legal approval", () => {
  assert.match(contract, /function blockerCopy\([\s\S]*?action: "review" \| "sign" \| "start"/);
  assert.match(contract, /Review is paused until this workspace’s legal template and signing policy are approved\./);
  assert.match(contract, /Signing is paused until this workspace’s legal template and signing policy are approved\./);
  assert.match(contract, /Starting work is paused until this workspace’s legal template and signing policy are approved\./);
  assert.doesNotMatch(contract, /Signing is unavailable until the agreement and signing policy are approved\./);
});

test("payment status keeps a refresh path when the server has not returned a stage", () => {
  assert.match(payment, /if \(stage === null \|\| !actionableStages\.has\(stage\)\)/);
  assert.match(payment, /aria-label="Refresh deal payment status"/);
  assert.match(payment, /Couldn’t load this deal\. Refresh to try again\./);
  assert.match(payment, /This update hasn’t been confirmed\./);
  assert.match(payment, /Retry same update/);
});

test("payment report language separates Brand statements from provider-confirmed funds", () => {
  assert.match(payment, /Historical Brand transfer report\. Receipt is not verified by Cosign\./);
  assert.match(payment, /Historical transfer report from your workspace\. Receipt is not verified by Cosign\./);
  assert.match(payment, /Funds received · verified by provider/);
  assert.match(payment, /Funds cleared · verified by provider/);
  assert.match(payment, /Funds returned · verified by provider/);
  assert.match(payment, /A historical transfer report is recorded; receipt remains unverified\./);
  assert.match(payment, /The Brand withdrew a historical transfer report\. Receipt is not verified\./);
  assert.match(payment, /Cosign payments aren’t available yet\. No payment was recorded/);
  assert.doesNotMatch(payment, /Mark transfer sent|Withdraw transfer report/);
  assert.doesNotMatch(payment, /Payment complete|Payment paid/);
});

test("under-review deals keep provider status visible and pause payment actions", () => {
  assert.match(payment, /"payment_in_progress", "completed", "brand_dispute"/);
  assert.match(payment, /if \(stage === "brand_dispute"\)/);
  assert.match(payment, /Payment actions are paused while the deal is under review\./);
  assert.match(payment, /Funds cleared · verified by provider\. \$\{pauseNote\}/);
  assert.match(payment, /Historical Brand transfer report\. Receipt is not verified by Cosign\. \$\{pauseNote\}/);
  assert.match(payment, /This saved update is paused while the deal is under review\. Its status will remain visible\./);
  assert.match(payment, /disputeStage \? "Under review"/);
  assert.match(payment, /pending && disputeStage \? <p className=\{styles\.detail\}/);
  assert.match(payment, /pending\.action === "report_sent" \|\| pending\.action === "withdraw_report"/);
  assert.doesNotMatch(payment, /const canReport/);
});

test("payment panel gives each role an accurate next step while Cosign checkout is pending", () => {
  assert.match(payment, /details\.can_create_obligation && stage === "payment_due" && role === "brand"/);
  assert.match(payment, /Payment is due\. Record the signed obligation here; Cosign checkout isn’t available yet\./);
  assert.match(payment, /Cosign checkout isn’t available yet\. Don’t arrange payment outside Cosign\./);
  assert.match(payment, /Review the submitted work below\. Cosign checkout doesn’t support this signed schedule yet/);
  assert.match(payment, /Cosign checkout doesn’t support this signed payment schedule yet/);
  assert.match(payment, /Completion approved\. Cosign checkout doesn’t support this signed schedule yet/);
  assert.doesNotMatch(payment, /Pay the Creator directly|arrange the transfer directly|confirm directly with the Brand/);
});

test("agreement and payment controls retain keyboard focus and touch targets", () => {
  assert.match(contractCss, /\.refresh \{ min-height: 44px/);
  assert.match(contractCss, /\.action:focus-visible, \.refresh:focus-visible/);
  assert.match(paymentCss, /\.refresh \{\s*min-height: 44px/);
  assert.match(paymentCss, /\.actions button:focus-visible,\s*\.refresh:focus-visible/);
});
