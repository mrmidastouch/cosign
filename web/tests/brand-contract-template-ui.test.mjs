import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const panel = await readFile(new URL(
  "../src/components/brand/brand-contract-template-panel.tsx", import.meta.url,
), "utf8");
const contracts = await readFile(new URL(
  "../src/components/brand/brand-contracts.tsx", import.meta.url,
), "utf8");
const route = await readFile(new URL(
  "../src/app/brand/contracts/page.tsx", import.meta.url,
), "utf8");

test("Brand templates stay private preferences and require explicit draft review", () => {
  assert.match(panel, /Reusable terms/);
  assert.match(panel, /New template/);
  assert.match(panel, /Use in draft/);
  assert.match(panel, /Edit/);
  assert.match(panel, /private, unsent draft/);
  assert.match(panel, /This saves only a Brand term preference/);
  assert.match(panel, /Retry same save/);
  assert.match(contracts, /Choose an unsent draft/);
  assert.match(contracts, /Review draft/);
  assert.match(contracts, /Review and save before anything changes/);
  assert.match(contracts, /Template values copied/);
});

test("Applying terms does not overwrite campaign-pinned compensation or bypass legal gates", () => {
  assert.match(contracts, /Compensation and deliverables stay pinned to the accepted campaign version/);
  assert.match(contracts, /template\?\.payment_schedule/);
  assert.match(contracts, /template\?\.additional_terms/);
  assert.doesNotMatch(contracts, /template\?\.(?:flat_pay_minor|commission_terms|deliverables_summary|due_at)/);
  assert.match(contracts, /className="brand-contracts__send" type="button" disabled[\s\S]{0,120}Send for signature/);
  assert.match(route, /if \(!brandContractsPreviewReady\(\)\) notFound\(\)/);
});
