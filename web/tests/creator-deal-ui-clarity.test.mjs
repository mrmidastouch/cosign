import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const deals = readFileSync(new URL("../src/components/deals/creator-deals.tsx", import.meta.url), "utf8");
const dealStages = readFileSync(new URL("../src/lib/payments/deal-stage.ts", import.meta.url), "utf8");
const workspace = readFileSync(new URL("../src/components/deals/creator-deal-workspace.tsx", import.meta.url), "utf8");
const workspaceStyles = readFileSync(new URL("../src/components/deals/creator-deal-workspace.module.css", import.meta.url), "utf8");

test("deal list distinguishes first-load errors from stale results after a failed refresh", () => {
  assert.match(deals, /deals\.length > 0\s*\? "Couldn’t refresh deal status\. Showing your last loaded deals\."/);
  assert.match(deals, /deals\.length > 0 \? "Retry refresh" : "Try again"/);
  assert.match(deals, /aria-busy=\{state === "loading" \|\| state === "more"\}/);
});

test("deal-list retry and paging controls cannot overlap a refresh or offer response", () => {
  assert.match(deals, /state === "loading" \|\| state === "error" \|\| state === "more"[\s\S]*?responseBusyFor !== null/);
  assert.match(deals, /aria-describedby=\{state === "more_error" \? "creator-deals-more-error"/);
  assert.match(deals, /role=\{responseErrors\[deal\.deal_id\.toLowerCase\(\)\] \? "alert" : "status"\}/);
});

test("workspace refresh preserves the last confirmed deal when a status refresh fails", () => {
  assert.match(workspace, /if \(hasCachedWorkspace\) \{[\s\S]*?setRefreshing\(true\);[\s\S]*?\} else \{[\s\S]*?setWorkspace\(null\)/);
  assert.match(workspace, /if \(hasCachedWorkspace\) \{\s*setState\("ready"\);\s*setRefreshError\(true\);/);
  assert.match(workspace, /Couldn’t refresh\. Showing the last loaded deal details\./);
  assert.match(workspaceStyles, /\.refreshError \{/);
});

test("product photo retries stay separate from deal and payment state", () => {
  assert.match(workspace, /setMediaRetry\(\(current\) => current \+ 1\)/);
  assert.match(workspace, /Some product photos couldn’t load\./);
  assert.match(workspace, /Product photos couldn’t load\./);
  assert.match(workspace, /mediaState === "loading"/);
});

test("deal guidance keeps work behind the signed-agreement gate", () => {
  assert.match(deals, /case "accepted_or_outreach":\s*return "Check agreement status in the deal workspace\. Work starts after signing\."/);
  assert.match(deals, /case "contract_pending":\s*return "The Brand is preparing the agreement\."/);
  assert.match(workspace, /case "accepted_or_outreach":\s*case "contract_pending":\s*return \{ label: "Next step", copy: "Checking agreement status…" \}/);
  assert.match(workspace, /preparing: \{ copy: "The Brand is preparing the agreement\." \}/);
});

test("Creator deal stages distinguish submitted, approved, payable, and unverified transfers", () => {
  assert.match(deals, /creator_marked_complete: "Completion submitted"/);
  assert.match(deals, /case "creator_marked_complete":\s*return "Your completion is with the Brand for review\."/);
  assert.match(deals, /approved: "Completion approved"/);
  assert.match(deals, /Cosign can’t track the payment terms in this agreement\./);
  assert.match(deals, /payment_due: presentDealPaymentStage\("payment_due"\)\.label/);
  assert.match(deals, /A payment obligation is recorded from the signed agreement\. This status does not confirm a transfer\./);
  assert.match(deals, /payment_in_progress: presentDealPaymentStage\("payment_in_progress"\)\.label/);
  assert.match(dealStages, /creatorDetail: "This older payment status isn’t verified by Cosign\. New payments must use Cosign checkout\."/);
  assert.match(deals, /completed: "Deal completed"/);
  assert.match(deals, /Open the workspace for any provider-confirmed payment status\./);
  assert.doesNotMatch(deals, /stageLabel[\s\S]{0,600}paid/i);
});

test("deal-list payment status separates Brand reports from provider-confirmed receipt", () => {
  assert.match(deals, /getDealPaymentPreflight\(client, dealId\)/);
  assert.match(deals, /details\.submission_status === "brand_reported_sent"[\s\S]*?Historical Brand transfer report\. Receipt is not verified\./);
  assert.match(deals, /details\.submission_status === "brand_reported_cancelled"[\s\S]*?The Brand withdrew a historical transfer report\. Receipt is not verified\./);
  assert.match(deals, /case "received": return "Funds received · verified by provider"/);
  assert.match(deals, /case "cleared": return "Funds cleared · verified by provider"/);
  assert.match(deals, /case "returned": return "Funds returned · verified by provider"/);
  assert.match(deals, /<span className=\{styles\.nextStepLabel\}>Payment status<\/span>/);
  assert.match(deals, /payment_due: presentDealPaymentStage\("payment_due"\)\.label/);
  assert.match(deals, /approved: "Completion approved"/);
  assert.doesNotMatch(deals, /Funds (?:received|cleared|returned)[^\n]*Brand reports/i);
});

test("Creator workspace distinguishes submission from Brand approval and directs approval to live payment status", () => {
  assert.match(workspace, /creator_marked_complete: "Completion submitted"/);
  assert.match(workspace, /approved: "Brand approved completion"/);
  assert.match(workspace, /stage === "approved" \|\| stage === "payment_due" \|\| stage === "payment_in_progress"[\s\S]*?"#deal-payment"/);
  assert.match(workspace, /stage === "approved" \|\| stage === "payment_due" \|\| stage === "payment_in_progress" \? "View payment status"/);
  assert.match(workspace, /<DealPaymentStatusPanel dealId=\{workspace\.deal_id\} userId=\{userId\}[\s\S]*?role="creator" initialStage=\{workspace\.deal_stage\}/);
});

test("late completion/payment callbacks cannot overwrite a different deal workspace", () => {
  assert.match(workspace, /const expectedDealId = dealId\.toLowerCase\(\);[\s\S]*?current\?\.deal_id === expectedDealId[\s\S]*?\[expectedDealId\]/);
});

test("deal-list paging retry has a specific accessible name", () => {
  assert.match(deals, /aria-label=\{state === "more_error" \? "Retry loading more deals" : "Load more deals"\}/);
});
