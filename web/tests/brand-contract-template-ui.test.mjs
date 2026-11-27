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
  assert.match(panel, /private draft for review/);
  assert.match(panel, /does not create, send, or sign a contract/);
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
  assert.match(contracts, /lifecycleStatus\?\.can_send/);
  assert.match(contracts, /Sign and send to Creator/);
  assert.match(contracts, /Agreement sending is unavailable\./);
  assert.match(route, /if \(!brandContractsPreviewReady\(\)\) notFound\(\)/);
});

test("Contract sending explains its blocker and refreshes after a stale version", () => {
  assert.match(contracts, /approved legal template and signing policy/);
  assert.match(contracts, /Choose a payment schedule and save the draft/);
  assert.match(contracts, /lifecycleStatus\.contract_version !== selected\.contract_version/);
  assert.match(contracts, /if \(code !== "retryable"\) \{\s*setSendAttempt\(null\);\s*setAcceptedConsentKey\(null\);\s*if \(code !== "invalid_request"\) \{\s*setLifecycleStatus\(null\);\s*setRetry\(/);
  assert.match(contracts, /if \(code === "retryable"\) \{\s*const current = await getDealContractLifecycleStatus\(client, userId, pending\.dealId\)/);
  assert.match(contracts, /\[\s*client, userId, retry, selected\?\.deal_id, selected\?\.contract_version,\s*selected\?\.contract_state, authMatchesOwner, authEpoch\]/,
    "lifecycle refreshes also restart when the server-authenticated route owner changes");
  assert.match(contracts, /Retry signature and send/);
});

test("template picker distinguishes agreements still loading or failed from an empty draft list", () => {
  assert.match(contracts, /loadState === "loading" && contracts\.length === 0 &&[\s\S]*?role="status">Loading agreements…/,
    "the picker waits for its agreement list before reporting that no draft is available");
  assert.match(contracts, /loadState === "error" && contracts\.length === 0 &&[\s\S]*?role="alert"[\s\S]*?Retry before choosing a draft\.[\s\S]*?Retry loading agreements/,
    "a failed first load offers an in-place retry instead of an empty-state dead end");
  assert.match(contracts, /loadState !== "loading" && loadState !== "error" && !contracts\.some\([\s\S]*?No editable \{kindLabels\[templateToUse\.campaign_kind\]\} draft in the agreements loaded so far\./,
    "the empty state appears only after a successful list response and explains pagination scope");
  assert.match(contracts, /loadState === "error" && contracts\.length > 0 &&[\s\S]*?Showing the loaded drafts\./,
    "a refresh failure keeps existing selectable drafts but identifies them as previously loaded");
});
