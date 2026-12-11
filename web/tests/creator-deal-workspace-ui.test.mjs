import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const workspace = readFileSync(new URL("../src/components/deals/creator-deal-workspace.tsx", import.meta.url), "utf8");
const styles = readFileSync(new URL("../src/components/deals/creator-deal-workspace.module.css", import.meta.url), "utf8");
const contract = readFileSync(new URL("../src/components/deals/creator-deal-contract-panel.tsx", import.meta.url), "utf8");

test("deal progress exposes each live phase without numbered step badges", () => {
  assert.match(workspace, /aria-label="Deal stages"/);
  assert.match(workspace, /aria-current=\{state === "current" \? "step" : undefined\}/);
  assert.match(workspace, /className=\{styles\.progressMarker\}/);
  assert.match(workspace, /state === "complete" \? "✓" : ""/);
  assert.doesNotMatch(workspace, /padStart\(2, "0"\)/);
});

test("current next-step guidance stays concise and tied to its live destination", () => {
  assert.match(workspace, /<p className=\{styles\.nextStepCopy\} aria-live="polite">\{agreement\?\.copy \?\? guidance\.copy\}<\/p>/);
  assert.match(workspace, /\? "#deal-payment" : "#deal-deliverables"/);
  assert.match(workspace, /href: "#deal-deliverables"/);
  assert.match(workspace, /href: "#deal-agreement"/);
  assert.match(workspace, /href: conversationHref/);
});

test("agreement guidance follows the verified contract state and available actions", () => {
  assert.match(contract, /termsReady && status\.can_review && status\.signing_policy_version\) return "review"/);
  assert.match(contract, /termsReady && status\.can_sign && contractConsentKey\(status\)\) return "sign"/);
  assert.match(contract, /status\.can_start\) return "start"/);
  assert.match(contract, /onProgressChange\(agreementProgress\(result, items\)\)/);
  assert.match(contract, /onProgressChange\("unavailable"\)/);
  assert.match(workspace, /workspaceRef\.current\?\.deal_id !== expectedDealId\) return;\s*setAgreement/);
  assert.match(workspace, /refreshVersion=\{agreementRefresh\}[\s\S]*?onProgressChange=\{updateAgreementProgress\}/);
});

test("accepted-deal guidance gives a direct route to the available Brand conversation", () => {
  assert.match(workspace, /stage === "accepted_or_outreach" \|\| stage === "contract_pending"\s*\? chatReady\s*\? \{ href: `\/deals\/\$\{dealId\}\/messages`, label: "Message the Brand" \}\s*:\s*roomReady\s*\? \{ href: `\/deals\/\$\{dealId\}\/room`, label: "Open campaign room" \}/);
  assert.match(workspace, /className=\{styles\.guidanceActions\}[\s\S]*?className=\{styles\.guidanceContact\}/);
  assert.match(styles, /\.guidanceActions \{[\s\S]*?flex-wrap: wrap/);
  assert.match(styles, /\.guidanceContact \{[\s\S]*?text-underline-offset: 4px/);
});

test("agreement, deliverables, payment, and messages share one continuous workspace rail", () => {
  assert.match(workspace, /<div className=\{styles\.workflowRail\}>[\s\S]*?id="deal-agreement"[\s\S]*?id="deal-deliverables"[\s\S]*?id="deal-payment"[\s\S]*?id="deal-messages"/);
  assert.match(workspace, /<CreatorDealContractPanel[^>]*dealId=\{workspace\.deal_id\} userId=\{userId\}[\s\S]*?onStageChange=\{updateDealStage\}/);
  assert.match(workspace, /<DealDeliverablesPanel[\s\S]*?role="creator"/);
  assert.match(workspace, /<DealPaymentStatusPanel[\s\S]*?role="creator"/);
  assert.match(styles, /\.workflowRail \{[\s\S]*?gap: 0;[\s\S]*?border: 1px solid var\(--workspace-border\)/);
  assert.match(styles, /\.statusAnchor \+ \.statusAnchor \{ border-top: 1px solid var\(--workspace-border\); \}/);
  assert.match(styles, /\.statusAnchor > section \{[\s\S]*?box-shadow: none;/);
});

test("messages remain available as simple rows within the deal workflow", () => {
  assert.match(workspace, /chatReady && <Link href=\{`\/deals\/\$\{workspace\.deal_id\}\/messages`\}/);
  assert.match(workspace, /roomReady && <Link href=\{`\/deals\/\$\{workspace\.deal_id\}\/room`\}/);
  assert.match(styles, /\.workspace :global\(\.creator-workspace__links a\) \{[\s\S]*?border-bottom: 1px solid var\(--workspace-border\);[\s\S]*?background: transparent;/);
});

test("private workspace clears and fences reads on Creator account switches", () => {
  assert.match(workspace, /client\.auth\.onAuthStateChange/);
  assert.match(workspace, /ownerFence\.current\.setOwner\(session\?\.user\.id \?\? null\)/);
  assert.match(workspace, /workspaceRef\.current = null;\s*setWorkspace\(null\);\s*setMedia\(null\)/);
  assert.match(workspace, /ownerFence\.current\.isCurrent\(read, expectedOwnerId\)/);
  assert.match(workspace, /This deal is available only to the Creator account that accepted it\./);
  assert.match(workspace, /SignOutControl destination="\/auth\?mode=signin" placement="inline"/);
  assert.match(workspace, /Sign in to the correct Creator account/);
});
