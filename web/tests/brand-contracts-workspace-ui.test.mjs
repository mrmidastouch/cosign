import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const contracts = await readFile(new URL(
  "../src/components/brand/brand-contracts.tsx", import.meta.url,
), "utf8");
const styles = await readFile(new URL(
  "../src/components/brand/brand-contracts.module.css", import.meta.url,
), "utf8");
const contractsPage = await readFile(new URL(
  "../src/app/brand/contracts/page.tsx", import.meta.url,
), "utf8");

test("loaded contract search explains its scope and returns focus after clearing", () => {
  assert.match(contracts, /Search loaded agreements by Creator or campaign/);
  assert.match(contracts, /aria-describedby="brand-contract-search-count"/);
  assert.match(contracts, /id="brand-contract-search-count">\{searchTerm/);
  assert.doesNotMatch(contracts, /id="brand-contract-search-count"[^>]*role="status"/);
  assert.match(contracts, /No loaded contracts match this search/);
  assert.match(contracts, /setContractSearch\(""\);\s*contractSearchRef\.current\?\.focus\(\)/);
});

test("pagination errors are announced next to an accessible retry action", () => {
  assert.match(contracts, /loadState === "more_error"[\s\S]{0,120}role="alert"[\s\S]{0,100}Couldn’t load more agreements\./);
  assert.match(contracts, /aria-label=\{loadState === "more_error" \? "Retry loading more agreements" : "Load more agreements"\}/);
  assert.match(contracts, /aria-describedby=\{loadState === "more_error" \? "brand-contracts-more-error" : undefined\}/);
  assert.ok(contracts.indexOf("className=\"brand-contracts__more\"")
    < contracts.indexOf("<BrandContractTemplatePanel"), "pagination should stay with contract results");
});

test("agreement labels keep private drafts and unsigned review distinct from signed contracts", () => {
  assert.match(contracts, /draft_generated: "Private draft · unsent"/);
  assert.match(contracts, /sent: "Sent to Creator"/);
  assert.match(contracts, /creator_review: "Creator reviewed · unsigned"/);
  assert.match(contracts, /signed: "Signed"/);
  assert.match(contracts, /The Creator reviewed this version\. It is unsigned and read-only\./);
  assert.match(contracts, /A newer version replaced this one\. This version is read-only\./);
  assert.match(contracts, /return labels\[card\.contract_state\] \?\? "Status unavailable"/);
});

test("contract list separates agreement state from work approval and payment stage", () => {
  assert.match(contracts, /brand-contracts__status[^>]*>[\s\S]*?\{contractStatus\(card\)\}/);
  assert.match(contracts, /brand-contracts__progress" aria-label="Work and payment status"/);
  assert.match(contracts, /creator_marked_complete:[\s\S]*?Awaiting Brand approval/);
  assert.match(contracts, /payment_due:[\s\S]*?label: "Payment due",[\s\S]*?Cosign checkout isn’t available yet; contact Cosign before paying\./);
  assert.match(contracts, /payment_in_progress:[\s\S]*?label: "Payment marked in progress",[\s\S]*?This older payment status isn’t verified by Cosign\. New payments must use Cosign checkout\./);
  assert.match(contracts, /completed:[\s\S]*?Deal complete[\s\S]*?This status does not confirm a payment transfer\./);
  assert.match(contracts, /function contractActionLabel\(card: BrandContractCard\): string[\s\S]*?Edit private draft[\s\S]*?Review draft[\s\S]*?View signed terms[\s\S]*?View terms and status/);
  assert.doesNotMatch(contracts, /\bPaid\b/);
  assert.match(styles, /:global\(\.brand-contracts__facts\)\s*\{[\s\S]*?border-top:[\s\S]*?border-bottom:/);
  assert.match(styles, /:global\(\.brand-contracts__progress\)\s*\{[\s\S]*?display: flex;[\s\S]*?flex-direction: column/);
});

test("refresh and lifecycle errors retain visible retry controls with announced loading states", () => {
  assert.match(contracts, /Updating agreement status…/);
  assert.match(contracts, /Showing the contracts already loaded/);
  assert.match(contracts, /Couldn’t load agreements\. Check your connection and try again\./);
  assert.match(contracts, /lifecycleFailure && <div className="brand-contracts__message" role="alert">[\s\S]*?Refresh agreement status/);
  assert.match(contracts, /aria-busy=\{loadState === "loading" \|\| loadState === "more"\}/);
});

test("agreement refresh rereads loaded pages and clears drafts on confirmed access loss", () => {
  assert.match(contracts, /refreshDealPages\(loadedBoundary\.current, read, isCurrent\)/);
  assert.match(contracts, /await listBrandContractCards\(client, userId, workspaceId, cursor\);\s*if \(current !== generation\.current\) return;\s*loadedBoundary\.current = oldestDealCursor\(page\.contracts\) \?\? loadedBoundary\.current;/);
  assert.match(contracts, /if \(!selected\) \{\s*if \(loadState === "ready"\) \{\s*sessions\.current\.delete\(selectedDealId\);\s*clearEditor\(\);/);
  assert.equal([...contracts.matchAll(/if \(isWorkspaceAccessError\(cause\)\) \{\s*clearWorkspaceData\(\);\s*setLoadState\("access_denied"\);/g)].length, 2);
  assert.match(contracts, /loadState !== "access_denied" && <BrandContractTemplatePanel/);
  assert.match(contracts, /loadState === "access_denied"[\s\S]*?role="alert">\s*<p>Agreements are no longer available in this workspace\./);
});

test("Creator and deal updates refresh the active Brand contract list and lifecycle", () => {
  assert.match(contractsPage, /<BrandContracts key=\{selected\.id\} workspaceId=\{selected\.id\} userId=\{data\.user\.id\}/);
  assert.match(contracts, /subscribeToMyNotificationChanges\(\s*client, userId, scheduleRefresh, scheduleRefresh,/);
  assert.match(contracts, /startVisibleOnlineRefreshPoll\(scheduleRefresh\)/);
  assert.match(contracts, /window\.addEventListener\("focus", scheduleRefresh\)/);
  assert.match(contracts, /window\.addEventListener\("pageshow", scheduleRefresh\)/);
  assert.match(contracts, /window\.addEventListener\("online", scheduleRefresh\)/);
  assert.match(contracts, /generation\.current \+= 1;[\s\S]{0,180}setRetry\(\(value\) => value \+ 1\)/);
  assert.match(contracts, /getDealContractLifecycleStatus\(client, userId, selected\.deal_id\)[\s\S]*?\}, \[client, userId, retry, selected\?\.deal_id/);
  assert.match(contracts, /const isCurrent = \(\) => active && current === generation\.current;/);
});

test("auth owner changes clear private drafts and fence pending Brand contract requests", () => {
  assert.match(contracts, /client\.auth\.onAuthStateChange\(\(_event, session\) =>/);
  assert.match(contracts, /const nextOwnerId = session\?\.user\.id\?\.toLowerCase\(\) \?\? null/);
  assert.match(contracts, /const clearEditor = useCallback\(\(\) => \{[\s\S]*?authGeneration\.current \+= 1;/);
  assert.match(contracts, /const clearWorkspaceData = useCallback\(\(\) => \{\s*generation\.current \+= 1;[\s\S]*?clearEditor\(\);/);
  assert.match(contracts, /sessionOwnerId\.current = nextOwnerId;\s*clearWorkspaceData\(\);/);
  for (const state of [
    "setContracts([])", "setCursor(null)", "setSelectedDealId(null)", "setBaseVersion(null)",
    "setSchedule(\"\")", "setAdditionalTerms(\"\")", "setSaveNotice(null)",
    "setSaveFailure(null)", "setLifecycleStatus(null)", "setLifecycleFailure(null)",
    "setSendAttempt(null)", "setTemplateToUse(null)", "sessions.current.clear()",
  ]) assert.ok(contracts.includes(state), `owner changes should clear ${state}`);
  assert.match(contracts, /authSessionOwnerId === undefined[\s\S]*?authSessionOwnerId === userId\.toLowerCase\(\)/);
  assert.match(contracts, /if \(authMatchesOwner !== true\) \{[\s\S]{0,140}return;\s*\}\s*let active = true;[\s\S]*?listBrandContractCards\(client, userId, workspaceId, before\)/);
  assert.match(contracts, /currentAuthGeneration === authGeneration\.current\) setLifecycleStatus\(status\)/);
  assert.match(contracts, /currentAuthGeneration !== authGeneration\.current\) return;/);
  assert.match(contracts, /if \(authMatchesOwner !== true \|\| !cursor/);
  assert.match(contracts, /Sign in with the Brand account that owns this workspace to continue\./);
});

test("Brand contract panels pass the server-authorized owner to every RPC path", () => {
  const templatePanel = contracts.match(/<BrandContractTemplatePanel[^>]+>/)?.[0] ?? "";
  assert.match(templatePanel, /workspaceId=\{workspaceId\} userId=\{userId\}/);
  assert.match(contracts, /saveBrandContractDraftTerms\(\s*client, userId,/);
  assert.match(contracts, /sendDealContractForCreatorReview\(client, \{\s*expectedUserId: userId/);
});

test("editor descriptions and notes length are available to assistive technology", () => {
  assert.match(contracts, /aria-describedby="brand-contract-editor-description brand-contract-editor-privacy"/);
  assert.match(contracts, /id="brand-contract-editor-description" className="brand-contracts__subtitle"/);
  assert.match(contracts, /id="brand-contract-editor-privacy" className="brand-contracts__privacy-note"/);
  assert.match(contracts, /id="brand-contract-additional-terms-count"[\s\S]*?\{additionalTerms\.length\} \/ 5,000 characters/);
  assert.match(contracts, /aria-describedby="brand-contract-additional-terms-count"/);
  assert.match(styles, /\.fieldHeading[\s\S]*?\.characterCount/);
});

test("sending requires current legal state and saved terms, with save shown first", () => {
  const sendHandler = contracts.match(/async function submitSend\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(sendHandler, /lifecycleStatus\.deal_id !== selected\.deal_id/);
  assert.match(sendHandler, /lifecycleStatus\.contract_version !== selected\.contract_version/);
  assert.match(sendHandler, /!savedDraftMatchesForm/);
  assert.match(contracts, /additionalTerms\.trim\(\) === \(selected\.additional_terms \?\? ""\)/);
  assert.match(contracts, /className="brand-contracts__send" type="button"[\s\S]*?disabled=\{lifecycleLoading \|\| sendBusy \|\| saveBusy \|\| !savedDraftMatchesForm[\s\S]*?!brandSignature\.trim\(\)[\s\S]*?!brandConsentAccepted/);
  assert.match(contracts, /Save draft changes before sending\./);
  assert.match(contracts, /lifecycleStatus\?\.can_send/);
  assert.match(contracts, /Save this private draft now\. Sending is available after the workspace has an approved legal template and signing policy\./);
  assert.match(styles, /\.brand-contracts__send:disabled[\s\S]*?cursor: not-allowed/);
});
