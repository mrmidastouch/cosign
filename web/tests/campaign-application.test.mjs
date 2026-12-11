import assert from "node:assert/strict";
import test from "node:test";
import { CampaignApplicationSession } from "../src/lib/campaign-application-session.ts";
import { CampaignApplicationWithdrawalSession } from "../src/lib/campaign-application-withdrawal-session.ts";
import { creatorAcceptedApplicationAction } from "../src/lib/creator-accepted-application-action.ts";
import { readFileSync } from "node:fs";
import {
  eligibleApplicationAccounts, hasDuplicateApplicationPlatforms,
  missingRequiredAccountPairs, wouldDuplicateApplicationPlatform,
} from "../src/lib/campaign-application-eligibility.ts";
import {
  getApplicationReceipt, getCreatorApplicationStatus, submitCampaignApplication,
  withdrawCampaignApplication,
} from "../src/lib/supabase/applications.ts";

const applicationId = "11111111-1111-4111-8111-111111111111";
const applicationComponent = readFileSync(new URL(
  "../src/components/board/campaign-application.tsx", import.meta.url,
), "utf8");
const campaignDetailComponent = readFileSync(new URL(
  "../src/components/campaigns/campaign-detail-page.tsx", import.meta.url,
), "utf8");
const creatorBoardComponent = readFileSync(new URL(
  "../src/components/board/creator-board.tsx", import.meta.url,
), "utf8");
const base = {
  campaignId: "22222222-2222-4222-8222-222222222222",
  expectedPublishedVersion: 3,
  selectedConnectionIds: ["account-a"],
  pitch: "I can create this",
};

test("campaign application drafts and receipts reset when account or campaign version changes", () => {
  assert.match(applicationComponent,
    /export function CampaignApplication\(props: CampaignApplicationProps\) \{\s*const key = `\$\{props\.userId\}:\$\{props\.detail\.campaign_id\}:\$\{props\.detail\.published_version\}`;\s*return <CampaignApplicationOwner key=\{key\} \{\.\.\.props\} \/>;\s*\}/);
  assert.match(applicationComponent, /if \(access === "ready"\) return <CampaignApplicationInstance \{\.\.\.props\} \/>/);
  assert.match(applicationComponent,
    /function CampaignApplicationInstance\(\{\s*detail, connections, existingReceipt, existingApplicationState, userId, latestBriefHref,\s*dealsReady, notificationsReady,\s*\}: CampaignApplicationProps\) \{/);
});

test("application receipt reflects the current decision state and offers a useful next step", () => {
  assert.match(applicationComponent, /function applicationReceiptTitle\(state: ApplicationState \| null, isNew: boolean\)/);
  assert.match(applicationComponent, /case "submitted": return "Application sent"/);
  assert.match(applicationComponent, /case "under_review": return "In review"/);
  assert.match(applicationComponent, /case "accepted": return "Accepted"/);
  assert.match(applicationComponent, /case "passed": return "Not selected"/);
  assert.match(applicationComponent, /case "under_review": return "The Brand is reviewing your application\."/);
  assert.match(applicationComponent, /receiptState === "accepted" && dealsReady && <Link href=\{creatorAcceptedApplicationAction\.href\}>\s*\{creatorAcceptedApplicationAction\.label\}/);
  assert.match(applicationComponent, /notificationsReady && \(receiptState === "submitted" \|\| receiptState === "under_review"\)/);
  assert.match(applicationComponent, /<Link href="\/notifications">Notifications<\/Link>/);
  assert.match(applicationComponent, /<Link href="\/board">Browse campaigns<\/Link>/);
  assert.match(applicationComponent, /role="status" aria-live="polite" aria-atomic="true"/);
});

test("confirming an application receipt leaves the decision unknown until a matching status read", () => {
  assert.match(applicationComponent, /function showApplicationReceipt\(applicationId: string\)[\s\S]*?setReceipt\(applicationId\);\s*setReceiptState\(null\);/);
  assert.match(applicationComponent, /showApplicationReceipt\(savedReceipt\)/);
  assert.match(applicationComponent, /matchingCreatorApplicationState\(receipt, status, receiptState\)/);
  assert.doesNotMatch(applicationComponent, /setReceiptState\("submitted"\)/);
});

test("accepted applications label the deals-list destination honestly in both entry points", () => {
  assert.deepEqual(creatorAcceptedApplicationAction, {
    href: "/deals",
    label: "View your deals",
  });
  assert.match(applicationComponent, /import \{ creatorAcceptedApplicationAction \} from "@\/lib\/creator-accepted-application-action"/);
  assert.match(creatorBoardComponent, /import \{ creatorAcceptedApplicationAction \} from "@\/lib\/creator-accepted-application-action"/);
  assert.match(creatorBoardComponent,
    /card\.creatorApplicationState === "accepted" && dealsReady\s*\? creatorAcceptedApplicationAction/);
});

test("application drafts report tab-local save status and explain required account selection", () => {
  assert.match(applicationComponent, /setDraftSaveState\("saved"\)/);
  assert.match(applicationComponent, /Draft saved in this tab\./);
  assert.match(applicationComponent, /Changes won’t be saved if you leave this page\./);
  assert.match(applicationComponent, /Select a verified account to continue\./);
});

test("campaign detail has a visible route back to campaign discovery", () => {
  const route = readFileSync(new URL("../src/app/board/campaigns/[id]/page.tsx", import.meta.url), "utf8");
  assert.match(route, /returnHref="\/board"/);
  assert.match(campaignDetailComponent, /<Link href=\{returnHref\} className=\{styles\.backToBoard\}>[\s\S]*?Campaigns/);
  assert.match(campaignDetailComponent, /dealsReady=\{creatorDealsPreviewReady\(\)\}[\s\S]*notificationsReady=\{creatorNotificationsPreviewReady\(\)\}/);
});

test("an uncertain application is persisted and resumes with the same request after reload", async () => {
  const persisted = [];
  const sent = [];
  const requestId = "44444444-4444-4444-8444-444444444444";
  const connectionId = "55555555-5555-4555-8555-555555555555";
  const original = new CampaignApplicationSession(async (attempt) => {
    sent.push(attempt);
    throw new Error("response lost");
  }, () => requestId, (attempt) => persisted.push(attempt));
  await assert.rejects(original.submit({ ...base, selectedConnectionIds: [connectionId] }), /response lost/);
  assert.equal(persisted.length, 1);
  assert.deepEqual(persisted[0], {
    ...base, selectedConnectionIds: [connectionId], requestId,
  });

  const resumed = new CampaignApplicationSession(async (attempt) => {
    sent.push(attempt);
    return applicationId;
  }, () => "66666666-6666-4666-8666-666666666666",
  (attempt) => persisted.push(attempt));
  assert.equal(resumed.restorePending(JSON.parse(JSON.stringify(persisted[0])),
    base.campaignId, base.expectedPublishedVersion), true);
  assert.equal(await resumed.retryPending(), applicationId);
  assert.deepEqual(sent[1], sent[0]);
  assert.equal(persisted.at(-1), null);
  assert.equal(resumed.hasPendingResult, false);
});

test("saved application attempts cannot restore into a different campaign version", () => {
  const attempt = { ...base, selectedConnectionIds: [], requestId:
    "44444444-4444-4444-8444-444444444444" };
  const session = new CampaignApplicationSession(async () => applicationId);
  assert.equal(session.restorePending(attempt, base.campaignId, base.expectedPublishedVersion + 1), false);
  assert.equal(session.hasPendingResult, false);
});

test("re-running pending restore keeps exact application and withdrawal retries persisted", () => {
  const connectionId = "55555555-5555-4555-8555-555555555555";
  const applicationAttempt = { ...base, selectedConnectionIds: [connectionId], requestId:
    "44444444-4444-4444-8444-444444444444" };
  const applicationSession = new CampaignApplicationSession(async () => applicationId);
  assert.equal(applicationSession.restorePending(applicationAttempt,
    base.campaignId, base.expectedPublishedVersion), true);
  assert.equal(applicationSession.restorePending(applicationAttempt,
    base.campaignId, base.expectedPublishedVersion), false);
  assert.equal(applicationSession.hasPendingResult, true);

  const withdrawalAttempt = {
    applicationId,
    campaignVersion: base.expectedPublishedVersion,
    expectedState: "submitted",
    requestId: "77777777-7777-4777-8777-777777777777",
  };
  const withdrawalSession = new CampaignApplicationWithdrawalSession(async () => "withdrawn_by_creator");
  assert.equal(withdrawalSession.restorePending(withdrawalAttempt,
    applicationId, base.expectedPublishedVersion), true);
  assert.equal(withdrawalSession.restorePending(withdrawalAttempt,
    applicationId, base.expectedPublishedVersion), false);
  assert.equal(withdrawalSession.hasPendingResult, true);

  assert.match(applicationComponent,
    /if \(session\.hasPendingResult\) return;\s*window\.sessionStorage\.removeItem\(attemptStorageKey\);/);
  assert.match(applicationComponent,
    /else if \(!withdrawalSession\.hasPendingResult\) \{\s*window\.sessionStorage\.removeItem\(withdrawalStorageKey\);/);
});

test("an unknown submission keeps its full input and exact request key", async () => {
  const sent = [];
  let first = true;
  const mutableInput = { ...base, selectedConnectionIds: ["account-a"] };
  const session = new CampaignApplicationSession(async (attempt) => {
    sent.push({ ...attempt, selectedConnectionIds: [...attempt.selectedConnectionIds] });
    if (first) {
      first = false;
      throw new Error("response lost");
    }
    return applicationId;
  }, () => "same-request-key");
  await assert.rejects(session.submit(mutableInput), /response lost/);
  mutableInput.selectedConnectionIds.push("account-b");
  await assert.rejects(session.submit(mutableInput), /Resolve the previous/);
  assert.equal(await session.retryPending(), applicationId);
  assert.equal(session.hasPendingResult, false);
  assert.deepEqual(sent, [
    { ...base, selectedConnectionIds: ["account-a"], requestId: "same-request-key" },
    { ...base, selectedConnectionIds: ["account-a"], requestId: "same-request-key" },
  ]);
});

test("an unavailable exact replay retains the original application attempt", async () => {
  let sends = 0;
  const session = new CampaignApplicationSession(async () => {
    sends++;
    throw new Error("network unavailable");
  }, () => "same-key");
  await assert.rejects(session.submit(base), /network unavailable/);
  await assert.rejects(session.retryPending(), /network unavailable/);
  assert.equal(sends, 2);
  assert.equal(session.hasPendingResult, true);
});

test("a definitive server rejection releases the attempt for correction", async () => {
  let id = 0;
  const session = new CampaignApplicationSession(async (attempt) => {
    if (attempt.pitch === "invalid") throw { code: "22023" };
    return applicationId;
  }, () => `key-${++id}`);
  await assert.rejects(session.submit({ ...base, pitch: "invalid" }),
    (error) => error.code === "22023");
  assert.equal(session.hasPendingResult, false);
  assert.equal(await session.submit(base), applicationId);
  assert.equal(id, 2);
});

test("eligibility uses only provider verified accounts of the required type", () => {
  const connection = (id, platform, state = "healthy", verified = "2026-09-25") => ({
    id, platform, state, ownership_verified_at: verified,
  });
  const connections = [
    connection("shop", "tiktok_shop"),
    connection("instagram", "instagram", "sync_pending"),
    connection("unverified", "tiktok_shop", "healthy", null),
    connection("revoked", "tiktok_shop", "revoked"),
  ];
  assert.deepEqual(eligibleApplicationAccounts({ campaign_type: "tiktok_shop", ugc: null },
    connections).accounts.map((account) => account.id), ["shop"]);
  assert.deepEqual(eligibleApplicationAccounts({ campaign_type: "meta_ads", ugc: null },
    connections).accounts.map((account) => account.id), ["instagram"]);
  assert.deepEqual(eligibleApplicationAccounts({ campaign_type: "ugc",
    ugc: { required_platform: "TikTok Shop" } }, connections).accounts.map((account) => account.id),
  ["shop"]);
  assert.equal(eligibleApplicationAccounts({ campaign_type: "ugc",
    ugc: { required_platform: "unknown provider" } }, connections).ruleAvailable, false);
  assert.equal(eligibleApplicationAccounts({ campaign_type: "ugc",
    ugc: { required_platform: null } }, connections).accountRequired, false);
});

test("applications allow different platforms and only the required platform pair", () => {
  const accounts = [
    { id: "instagram-one", platform: "instagram" },
    { id: "instagram-two", platform: "instagram" },
    { id: "instagram-three", platform: "instagram" },
    { id: "tiktok-one", platform: "tiktok" },
  ];
  assert.equal(hasDuplicateApplicationPlatforms(
    ["instagram-one", "tiktok-one"], accounts), false);
  assert.equal(hasDuplicateApplicationPlatforms(
    ["instagram-one", "instagram-two"], accounts), true);
  assert.equal(wouldDuplicateApplicationPlatform(
    ["instagram-one"], "instagram-two", accounts), true);
  assert.equal(wouldDuplicateApplicationPlatform(
    ["instagram-one"], "tiktok-one", accounts), false);
  assert.equal(hasDuplicateApplicationPlatforms(
    ["instagram-one", "instagram-two"], accounts, ["instagram"]), false);
  assert.equal(wouldDuplicateApplicationPlatform(
    ["instagram-one"], "instagram-two", accounts, ["instagram"]), false);
  assert.equal(wouldDuplicateApplicationPlatform(
    ["instagram-one", "instagram-two"], "instagram-three", accounts, ["instagram"]), true);
  assert.deepEqual(missingRequiredAccountPairs(
    ["instagram-one"], accounts, ["instagram"]), ["instagram"]);
  assert.deepEqual(missingRequiredAccountPairs(
    ["instagram-one", "instagram-two"], accounts, ["instagram"]), []);
  assert.equal(hasDuplicateApplicationPlatforms(
    ["instagram-one", "instagram-two", "instagram-three"], accounts, ["instagram"]), true);
});

test("submission and own receipt call only the narrow authenticated RPCs", async () => {
  const calls = [];
  const client = { rpc: async (operation, args) => {
    calls.push({ operation, args });
    return { data: operation === "get_application_receipt" ? null : applicationId, error: null };
  } };
  assert.equal(await submitCampaignApplication(client, { ...base, requestId: "request-key" }),
    applicationId);
  assert.equal(await getApplicationReceipt(client, base.campaignId, 3), null);
  assert.deepEqual(calls, [
    { operation: "submit_campaign_application", args: {
      p_campaign_id: base.campaignId, p_expected_published_version: 3,
      p_selected_connection_ids: ["account-a"], p_pitch: base.pitch,
      p_request_id: "request-key",
    } },
    { operation: "get_application_receipt", args: {
      p_campaign_id: base.campaignId, p_campaign_version: 3,
    } },
  ]);
});

test("Creator application status is read through the own-record RPC and validated", async () => {
  const calls = [];
  const status = { application_id: applicationId, application_state: "accepted" };
  const client = { rpc: async (operation, args) => {
    calls.push({ operation, args });
    return { data: [status], error: null };
  } };
  assert.deepEqual(await getCreatorApplicationStatus(client, base.campaignId, 3), status);
  assert.deepEqual(calls, [{ operation: "get_creator_application_status", args: {
    p_campaign_id: base.campaignId, p_campaign_version: 3,
  } }]);

  const emptyClient = { rpc: async () => ({ data: [], error: null }) };
  assert.equal(await getCreatorApplicationStatus(emptyClient, base.campaignId, 3), null);
  const malformedClient = { rpc: async () => ({
    data: [{ application_id: applicationId, application_state: "secret" }], error: null,
  }) };
  await assert.rejects(getCreatorApplicationStatus(malformedClient, base.campaignId, 3),
    /status could not be confirmed/);
});

test("Creator withdrawal calls the owner-authorized, version-guarded RPC", async () => {
  const calls = [];
  const client = { rpc: async (operation, args) => {
    calls.push({ operation, args });
    return { data: "withdrawn_by_creator", error: null };
  } };
  const input = {
    applicationId,
    campaignVersion: 3,
    expectedState: "under_review",
    requestId: "77777777-7777-4777-8777-777777777777",
  };
  assert.equal(await withdrawCampaignApplication(client, input), "withdrawn_by_creator");
  assert.deepEqual(calls, [{ operation: "withdraw_campaign_application", args: {
    p_application_id: applicationId,
    p_campaign_version: 3,
    p_expected_state: "under_review",
    p_request_id: input.requestId,
  } }]);

  await assert.rejects(withdrawCampaignApplication(client, { ...input, campaignVersion: 0 }),
    /no longer eligible/);
  const malformedClient = { rpc: async () => ({ data: "submitted", error: null }) };
  await assert.rejects(withdrawCampaignApplication(malformedClient, input), /not confirmed/);
});

test("uncertain Creator withdrawal retries the same exact state and request key", async () => {
  const sent = [];
  const persisted = [];
  let rejectFirst = true;
  const requestId = "88888888-8888-4888-8888-888888888888";
  const session = new CampaignApplicationWithdrawalSession(async (attempt) => {
    sent.push(attempt);
    if (rejectFirst) {
      rejectFirst = false;
      throw new Error("response lost");
    }
    return "withdrawn_by_creator";
  }, () => requestId, (attempt) => persisted.push(attempt));
  const input = { applicationId, campaignVersion: 3, expectedState: "submitted" };
  await assert.rejects(session.withdraw(input), /response lost/);
  assert.equal(session.hasPendingResult, true);
  assert.deepEqual(persisted[0], { ...input, requestId });
  assert.equal(await session.retryPending(), "withdrawn_by_creator");
  assert.deepEqual(sent[1], sent[0]);
  assert.equal(persisted.at(-1), null);
  assert.equal(session.hasPendingResult, false);

  const restored = new CampaignApplicationWithdrawalSession(async () => "withdrawn_by_creator");
  assert.equal(restored.restorePending(persisted[0], applicationId, 4), false);
});

test("pending application receipts offer a confirmed, retryable withdrawal", () => {
  assert.match(applicationComponent,
    /\(receiptState === "submitted" \|\| receiptState === "under_review"\)/);
  assert.match(applicationComponent, /Withdraw application/);
  assert.match(applicationComponent, /Confirm withdrawal/);
  assert.match(applicationComponent, /Retry withdrawal/);
  assert.match(applicationComponent,
    /cosign:campaign-application-withdrawal:\$\{userId\}:\$\{detail\.campaign_id\}:\$\{detail\.published_version\}/);
});

test("an exact withdrawn status confirms the pending attempt without resending it", async () => {
  let mutations = 0;
  const requestId = "88888888-8888-4888-8888-888888888888";
  const persisted = [];
  const session = new CampaignApplicationWithdrawalSession(async () => {
    mutations += 1;
    throw new Error("response lost");
  }, () => requestId, (attempt) => persisted.push(attempt));
  await assert.rejects(session.withdraw({ applicationId, campaignVersion: 3, expectedState: "submitted" }), /response lost/);
  assert.equal(session.confirmPendingFromStatus({
    application_id: requestId, application_state: "withdrawn_by_creator",
  }), false);
  assert.equal(session.confirmPendingFromStatus({ application_id: applicationId, application_state: "submitted" }), false);
  assert.equal(session.confirmPendingFromStatus({
    application_id: applicationId, application_state: "withdrawn_by_creator",
  }), true);
  assert.equal(session.hasPendingResult, false);
  assert.equal(persisted.at(-1), null);
  assert.equal(mutations, 1);
});

test("the Creator Board application stores attempts under the exact signed-in user and campaign version", () => {
  assert.match(applicationComponent,
    /cosign:campaign-application:\$\{userId\}:\$\{detail\.campaign_id\}:\$\{detail\.published_version\}/);
  assert.match(applicationComponent,
    /session\.restorePending\(attempt, detail\.campaign_id, detail\.published_version\)/);
  assert.match(applicationComponent,
    /setUncertain\(true\);\s*setExpanded\(true\);/);
  assert.match(campaignDetailComponent,
    /existingReceipt=\{existingReceipt\}[\s\S]*existingApplicationState=\{applicationStatus\?\.application_state \?\? null\}/);
});
