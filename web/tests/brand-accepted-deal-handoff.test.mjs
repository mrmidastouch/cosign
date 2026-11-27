import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const applicants = await readFile(new URL(
  "../src/components/brand/brand-applicants.tsx", import.meta.url,
), "utf8");
const contractsPage = await readFile(new URL(
  "../src/app/brand/contracts/page.tsx", import.meta.url,
), "utf8");
const contracts = await readFile(new URL(
  "../src/components/brand/brand-contracts.tsx", import.meta.url,
), "utf8");

test("accepted applications link directly to the workspace-scoped agreement draft", () => {
  assert.match(applicants, /selected\.application_state === "accepted"/);
  assert.match(applicants, /acceptedDealIds\[selected\.application_id\] && ready\.Contracts/);
  assert.match(applicants, /\/brand\/contracts\?workspace=\$\{encodeURIComponent\(workspaceId\)\}&deal=\$\{encodeURIComponent\(acceptedDealIds\[selected\.application_id\]\)\}/);
  assert.match(applicants, />\s*Prepare agreement\s*</);
  assert.match(applicants, /acceptedDealIds\[selected\.application_id\] && ready\.Inbox/);
});

test("agreement deep links require an explicit workspace and an active Brand membership", () => {
  assert.match(contractsPage, /deal && !uuid\.test\(deal\)/);
  assert.match(contractsPage, /deal && !workspace/);
  assert.match(contractsPage, /listActiveBrandInboxWorkspaces\(client, data\.user\.id\)/);
  assert.match(contractsPage, /workspaces\.find\(\(option\) => option\.id === workspace\.toLowerCase\(\)\)/);
  assert.match(contractsPage, /<BrandContracts key=\{selected\.id\}[^>]*workspaceId=\{selected\.id\}/);
  assert.match(contractsPage, /initialDealId=\{deal\?\.toLowerCase\(\)\}/);
});

test("deep-linked drafts open only when returned by the workspace-scoped contract API", () => {
  assert.match(contracts, /listBrandContractCards\(client, userId, workspaceId, before\)/,
    "the workspace-scoped contract list is also pinned to its authenticated route owner");
  assert.match(contracts, /getBrandContractCard\(client, userId, workspaceId, initialDealId\)/);
  assert.match(contracts, /initialDealHandled\.current === initialDealId/);
  assert.match(contracts, /initialDealHandled\.current = null/);
  assert.match(contracts, /if \(linkedLookup\.card\) openEditor\(linkedLookup\.card\)/);
  assert.match(contracts, /That agreement isn’t available in this Brand workspace yet\./);
});

test("agreement cards link into the real deal workspace with the same workspace context", () => {
  assert.match(contracts, /inboxReady && <a[\s\S]*?\/brand\/inbox\/\$\{encodeURIComponent\(card\.deal_id\)\}\?workspace=\$\{encodeURIComponent\(workspaceId\)\}/);
  assert.match(contracts, />\s*Open deal workspace\s*</);
  assert.match(contracts, /lifecycleStatus\?\.can_send/);
  assert.match(contracts, /className="brand-contracts__send" type="button"/);
});
