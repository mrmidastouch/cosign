import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const component = readFileSync(new URL("../src/components/brand/brand-billing.tsx", import.meta.url), "utf8");
const css = readFileSync(new URL("../src/app/globals.css", import.meta.url), "utf8");

test("Brand Billing page and dialog expose their title as the correct heading", () => {
  assert.match(component, /<main className="brand-billing__main" aria-labelledby=\{`\$\{prefix\}-title`\}>/);
  assert.match(component, /<BillingInformation prefix=\{prefix\} headingLevel="h1"\/>/);
  assert.match(component, /<dialog[^>]+aria-labelledby=\{`\$\{prefix\}-title`\}/);
  assert.match(component, /<BillingInformation prefix=\{prefix\} headingLevel="h2"\/>/);
  assert.match(component, /const Heading = headingLevel/);
});

test("Brand Billing controls have accessible names, reasons, targets, and focus indicators", () => {
  assert.match(component, /aria-haspopup="dialog"/);
  assert.match(component, /aria-label="Close billing and plan"/);
  assert.match(component, /disabled aria-describedby=\{`\$\{prefix\}-funding-status`\}/);
  assert.match(css, /\.brand-billing__trigger\s*\{[^}]*min-height: 44px/);
  assert.match(css, /\.brand-billing__close\s*\{[^}]*width: 44px; height: 44px/);
  assert.match(css, /\.brand-billing__trigger:focus-visible[^}]*outline: 3px solid/);
});
