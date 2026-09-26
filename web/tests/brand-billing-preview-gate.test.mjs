import assert from "node:assert/strict";
import test from "node:test";
import { brandBillingPreviewAllowed } from "../src/lib/brand-billing-preview.mjs";

test("Brand billing requires an explicit flag and an available Brand Desk", () => {
  assert.equal(brandBillingPreviewAllowed(undefined, true), false);
  assert.equal(brandBillingPreviewAllowed("false", true), false);
  assert.equal(brandBillingPreviewAllowed("true", false), false);
  assert.equal(brandBillingPreviewAllowed("true", true), true);
});
