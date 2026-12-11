import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const component = readFileSync(new URL("../src/components/brand/brand-billing.tsx", import.meta.url), "utf8");
const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");
const billingCss = readFileSync(new URL("../src/components/brand/brand-billing.module.css", import.meta.url), "utf8");

test("Brand Billing page and dialog expose their title as the correct heading", () => {
  assert.match(component, /<main className="brand-billing__main" aria-labelledby=\{`\$\{prefix\}-title`\}>/);
  assert.match(component,
    /<BillingInformation prefix=\{prefix\} headingLevel="h1"\s+actions=\{<Link className="brand-billing__back"/);
  assert.match(component, /<dialog[^>]+aria-labelledby=\{`\$\{prefix\}-title`\}/);
  assert.match(component, /<BillingInformation prefix=\{prefix\} headingLevel="h2"\/>/);
  assert.match(component, /const Heading = headingLevel/);
  assert.match(component, /Paid plans are unavailable\./);
});

test("Brand Billing controls have accessible names, reasons, targets, and focus indicators", () => {
  assert.match(component, /aria-haspopup="dialog"/);
  assert.match(component, /aria-label="Close billing and plan"/);
  assert.match(component, /Campaign payments aren’t available yet\. When enabled, Brands will pay Creators through Cosign\./);
  assert.doesNotMatch(component, /Pay the Creator directly|arrange payment directly/i);
  assert.doesNotMatch(component, /Add campaign funds|Transfer funds|Withdraw funds|Configure funding/);
  assert.match(css, /\.brand-billing__trigger\s*\{[^}]*min-height: 44px/);
  assert.match(css, /\.brand-billing__close\s*\{[^}]*width: 44px; height: 44px/);
  assert.match(css, /\.brand-billing__trigger:focus-visible[^}]*outline: 3px solid/);
});

test("Brand billing separates signed terms, obligations, Brand reports, and provider status", () => {
  assert.match(component, /<dt>Signed terms<\/dt>/);
  assert.match(component, /<dt>Obligation<\/dt>/);
  assert.match(component, /<dt>Brand report<\/dt>/);
  assert.match(component, /<dt>Provider status<\/dt>/);
  assert.match(component, /function signedTermsValue\(payment: DealPaymentPreflight, amount: string \| null\): string/);
  assert.match(component, /function obligationValue\(payment: DealPaymentPreflight\): string \{\s*if \(payment\.obligation_id\) \{\s*return "Recorded";/);
  assert.match(component, /Historical report · unverified/);
  assert.match(component, /Historical report withdrawn/);
  assert.match(component, /Receipt confirmed · not cleared/);
  assert.match(component, /Funds cleared/);
  assert.match(component, /Funds returned/);
  assert.match(component, /Brand reports aren’t payment confirmation; provider status needs verification/);
  assert.doesNotMatch(component, /setBalance|balanceMinor|availableBalance/);
  assert.match(billingCss, /\.paymentStages\s*\{[^}]*grid-template-columns: repeat\(4, minmax\(0, 1fr\)\)/);
  assert.match(billingCss, /@media \(max-width: 680px\)[\s\S]*?\.paymentStages\s*\{[^}]*grid-template-columns: repeat\(2, minmax\(0, 1fr\)\)/);
});

test("unknown payment statuses always resolve to a truthful display value", () => {
  assert.match(component, /function brandReportValue\(payment: DealPaymentPreflight\): string \{[\s\S]*?switch \(payment\.submission_status\) \{[\s\S]*?default: return "Unavailable";/);
  assert.match(component, /function providerConfirmationValue\(payment: DealPaymentPreflight\): string \{[\s\S]*?switch \(payment\.funding_status\) \{[\s\S]*?default: return "Unavailable";/);
});

test("Brand payment records have compact loading, empty, error, and retry states", () => {
  assert.match(component, /Loading deal payment records…/);
  assert.match(component, /No accepted deals yet\./);
  assert.match(component, /Couldn’t load deal payment records\./);
  assert.match(component, /Loaded values may be out of date\./);
  assert.match(component, /aria-label="Refresh deal payment records"/);
  assert.match(component, /Retry status/);
  assert.match(component, /Retry loading more/);
  assert.match(component, /role="alert"/);
  assert.match(component, /role="status"/);
});
