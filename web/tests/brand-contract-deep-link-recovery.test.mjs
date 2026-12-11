import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const contracts = await readFile(new URL(
  "../src/components/brand/brand-contracts.tsx", import.meta.url,
), "utf8");

test("an accepted-deal deep link resolves the exact card and initializes the draft editor", () => {
  assert.match(contracts, /function retryInitialDealLookup\(\) \{[\s\S]*?initialDealHandled\.current = null;[\s\S]*?setDeepLinkFailure\(false\);[\s\S]*?setLoadState\("loading"\);[\s\S]*?setRetry\(\(value\) => value \+ 1\)/);
  assert.match(contracts, /That agreement isn’t available in this Brand workspace yet\./);
  assert.match(contracts, /onClick=\{retryInitialDealLookup\}[\s\S]*?Retry loading agreement/);
  assert.match(contracts, /card: page\.items\.find\(\(row\) => row\.deal_id === initialDealId\)\s*\?\? await getBrandContractCard\(client, userId, workspaceId, initialDealId\)/);
  assert.match(contracts, /if \(initialDealHandled\.current === initialDealId \|\| loadState !== "ready"\s*\|\| linkedLookup\?\.dealId !== initialDealId\) return;/);
  assert.match(contracts, /if \(linkedLookup\.card\) openEditor\(linkedLookup\.card\)/);
  assert.match(contracts, /setBaseVersion\(card\.contract_version\);\s*setSchedule\(template\?\.payment_schedule \?\? card\.payment_schedule/);
});
