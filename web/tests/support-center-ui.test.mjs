import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { mergeSupportMessageHistory } from "../src/lib/support-message-history.ts";

const component = await readFile(new URL(
  "../src/components/support/support-center.tsx", import.meta.url,
), "utf8");
const styles = await readFile(new URL(
  "../src/components/support/support-center.module.css", import.meta.url,
), "utf8");
const conversation = await readFile(new URL(
  "../src/components/support/support-conversation.tsx", import.meta.url,
), "utf8");
const supportRoute = await readFile(new URL(
  "../src/app/app/support/page.tsx", import.meta.url,
), "utf8");
const staffQueue = await readFile(new URL(
  "../src/components/staff/support-queue.tsx", import.meta.url,
), "utf8");
const staffSupportRoute = await readFile(new URL(
  "../src/app/staff/support/page.tsx", import.meta.url,
), "utf8");

test("support form keeps account-scoped reads and attaches screenshots to saved technical cases", () => {
  assert.match(component, /runWithOwnerAccess\(client, userId, async \(ownerClient\) => \{[\s\S]*?listMySupportTickets\(ownerClient, before\)/);
  assert.match(component, /runWithOwnerAccess\(client, userId, \(ownerClient\) => createSupportTicket\(ownerClient, attempt\)\)/);
  assert.match(component, /SUPPORT_CATEGORIES\.map/);
  assert.match(component, /href=\{`\/app\/support\?ticket=\$\{receiptID\}`\}/);
  assert.match(component, /<SupportCaseScreenshot key=\{receiptID\} ticketId=\{receiptID\} userId=\{userId\} canUpload/);
  assert.match(conversation, /!sessionChanged && ticket.category === "technical" && <SupportCaseScreenshot/);
  assert.match(component, /Send a private message to Cosign Support\./);
  assert.match(component, /Don’t include passwords, bank or payment details, or tax IDs\./);
  assert.doesNotMatch(component, /<input[^>]+type="file"/);
  assert.doesNotMatch(component, /\.from\(["']support_tickets["']\)/);
});

test("conversation load failures stay separate from reply success and retain the failed page cursor", () => {
  assert.match(conversation, /const \[loadError, setLoadError\] = useState<string \| null>\(null\)/);
  assert.match(conversation, /failedLoadRef\.current = \{ cursor: next, append \};\s*setFailedLoad\(failedLoadRef\.current\)/);
  assert.match(conversation, /role="region"[\s\S]*?aria-busy=\{loading\}/);
  assert.match(conversation, /loadError && <div className="support-notice support-notice--error" role="alert">/);
  assert.match(conversation, /loadMessages\(failedLoad\?\.cursor \?\? null, failedLoad\?\.append \?\? false\)/);
  assert.match(conversation, /setNotice\(\{ kind: "status", text: "Reply sent\." \}\)/);
  assert.match(conversation, /aria-describedby=\{\"support-reply-count-\" \+ ticket\.ticket_id\}/);
  assert.match(conversation, /cursor && !loadError/);
});

test("requester support conversations refresh privately and retain paged history", () => {
  assert.match(supportRoute, /userId=\{data\.user\.id\}/);
  assert.match(component, /userId: string;/);
  assert.match(component, /ticket=\{selected\} staff=\{false\} userId=\{userId\}/);
  assert.match(component, /client\.auth\.onAuthStateChange/);
  assert.match(component, /authMatchesRef\.current = false/);
  assert.match(component, /setTickets\(\[\]\)/);
  assert.match(conversation, /subscribeToMyNotificationChanges\(/);
  assert.match(conversation, /setInterval\(\(\) => \{/);
  assert.match(conversation, /window\.addEventListener\("focus", scheduleRefresh\)/);
  assert.match(conversation, /document\.addEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(conversation, /authMatchesRef\.current = false/);
  assert.match(conversation, /if \(staff \|\| !active[\s\S]*?withOwner\(\(ownerClient\) => getMySupportTicket\(ownerClient, ticket\.ticket_id\)\)/);
  assert.match(conversation, /mergeSupportMessageHistory\(existing, page\.items\)/);
  assert.match(conversation, /!append && overlaps \? cursorRef\.current\s*: page\.hasMore \? page\.nextCursor : null/);
  assert.match(conversation, /if \(loadingEarlier\.current\) \{\s*if \(!append\) pendingHistoryRefresh\.current = true;\s*return;\s*\}[\s\S]*?loadingEarlier\.current = append/);
  assert.match(component, /Replies appear here\./);
});

test("private support cases wait for the browser session to match the server owner", () => {
  assert.match(component, /const authMatchesRef = useRef\(false\)/);
  assert.match(component, /if \(event === "INITIAL_SESSION"\) \{[\s\S]*?if \(!matchesOwner\) \{\s*invalidateOwner\(\);[\s\S]*?authMatchesRef\.current = true;\s*const saved = readSupportCreateAttempt\(attemptKey,[\s\S]*?setOwnerReady\(true\);/);
  assert.match(component, /if \(listBusy\.current \|\| !authMatchesRef\.current\) return;/);
  assert.match(component, /if \(!ownerReady\) \{\s*return <main[\s\S]*?Checking your sign-in…/);
  assert.match(component, /key=\{`\$\{props\.userId\.toLowerCase\(\)\}:\$\{props\.mode \?\? "contact"\}:\$\{props\.selectedTicketID \?\? ""\}`\}/);
});

test("staff queue is bound to its authenticated owner and refreshes while visible", () => {
  assert.match(staffSupportRoute, /userId=\{userId\}/);
  assert.match(staffSupportRoute, /SupportQueue key=\{userId\.toLowerCase\(\)\}/);
  assert.match(staffQueue, /userId: string;/);
  assert.match(staffQueue, /observeStaffSession\(client, userId,/);
  assert.match(staffQueue, /const authMatchesRef = useRef\(false\)/);
  assert.match(staffQueue, /authMatchesRef\.current = false/);
  assert.match(staffQueue, /requestGeneration\.current \+= 1/);
  assert.match(staffQueue, /setTickets\(\[\]\)/);
  assert.match(staffQueue, /setSelectedID\(null\)/);
  assert.match(staffQueue, /setInterval\(scheduleRefresh, 15000\)/);
  assert.match(staffQueue, /window\.addEventListener\("focus", scheduleRefresh\)/);
  assert.match(staffQueue, /document\.addEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(staffQueue, /disabled=\{loading \|\| sessionChanged\}/);
  assert.match(staffQueue, /refreshSupportQueue\(through, read, isCurrent\)/);
  assert.doesNotMatch(conversation, /listSupportTickets/);
  assert.match(conversation, /staff \? \(\) => \{\} : subscribeToMyNotificationChanges/);
});

test("support message refresh merges duplicate rows and preserves chronological history", () => {
  const older = { message_id: "older", created_at: "2026-10-20T10:00:00.000Z", body: "old" };
  const current = { message_id: "current", created_at: "2026-10-20T10:01:00.000Z", body: "before update" };
  const refreshed = { ...current, body: "authoritative update" };
  const newer = { message_id: "newer", created_at: "2026-10-20T10:02:00.000Z", body: "new" };
  assert.deepEqual(mergeSupportMessageHistory([older, current], [refreshed, newer]), [
    older, refreshed, newer,
  ]);
});

test("requester case refresh keeps the loaded range and the newer version of overlapping cases", () => {
  assert.match(component, /const loadedThrough = useRef\(initial\.nextCursor\)/);
  assert.match(component, /compareIsoTimestamps\(left\.updated_at, right\.updated_at\)/);
  assert.match(component, /refreshLoadedPages\(\s*1, read, \(ticket\) => ticket\.ticket_id, isCurrent,\s*through \? \{ cursor: through, compare: compareCaseCursors \}/);
  assert.match(component, /if \(!result \|\| !isCurrent\(\)\) return;[\s\S]*?previous && previous\.version > item\.version \? previous : item/);
  assert.match(component, /if \(last \|\| !append\) loadedThrough\.current = last[\s\S]*?setCursor\(page\.nextCursor\)/);
  assert.match(component, /if \(cause instanceof OwnerSessionMismatchError\) \{\s*invalidateOwner\(\);/);
});

test("case loading, refresh, and older-page failures have separate retry states", () => {
  assert.match(component, /useState<"idle" \| "refresh" \| "more">\("idle"\)/);
  assert.match(component, /setLoading\(append \? "more" : "refresh"\)/);
  assert.match(component, /if \(append && error\.operation !== "unavailable"\) setMoreError\(error\.message\);[\s\S]*?else setListError\(error\.message\)/);
  assert.match(component, /Couldn’t refresh your cases\. Showing the last loaded cases\./);
  assert.match(component, /onClick=\{\(\) => \{ void refresh\(true\); \}\}>Retry older cases/);
  assert.match(component, /aria-busy=\{loading !== "idle"\}/);
  assert.match(component, /role=\{tickets\.length > 0 \? "status" : "alert"\}/);
});

test("form labels, limits, and idempotent retry guidance stay connected for assistive technology", () => {
  assert.match(component, /htmlFor="support-category"/);
  assert.match(component, /htmlFor="support-subject"/);
  assert.match(component, /id="support-subject" maxLength=\{140\} minLength=\{5\} required[\s\S]*?aria-describedby="support-subject-hint"/);
  assert.match(component, /htmlFor="support-details"/);
  assert.match(component, /<textarea id="support-details" rows=\{6\} minLength=\{10\} maxLength=\{4000\} required[\s\S]*?aria-describedby=\{mode === "contact" && \(pending\?\.category \?\? category\) === "moderation_appeal"\s*\? "support-appeal-hint support-details-hint support-details-count"\s*: "support-details-hint support-details-count"\}/);
  assert.match(component, /id="support-appeal-hint"[^>]*>\s*Include the moderation action/);
  assert.match(component, /id="support-details-hint"[^>]*>10–4,000 characters\./);
  assert.match(component, /id="support-details-count"[^>]*>\{detailLength\}\/4,000 characters/);
  assert.match(component, /const attempt = pendingRef\.current \?\? \{/);
  assert.match(component, /requestId: crypto\.randomUUID\(\)/);
  assert.match(component, /This retries the original request without creating a second case\./);
  assert.match(component, /Retry same message/);
  assert.match(component, /Retry same report/);
});

test("case creation does not restore its receipt after a session switch during refresh", () => {
  assert.match(component, /getMySupportTicket\(ownerClient, result\.ticketId\)[\s\S]*?refresh\(\),\s*\]\);\s*if \(!authMatchesRef\.current \|\| sessionGeneration\.current !== requestedSession\) return;\s*setSelectedID\(result\.ticketId\);\s*if \(linkedCase\) setSelectedTicket\(linkedCase\);\s*\}\s*setNotice\(\{ kind: "status"/);
});

test("support copy names the next step and reflects who is waiting", () => {
  assert.match(component, /Tell us what happened, what you expected, and how to reproduce it\./);
  assert.match(component, /Your account changed\. Reload this page to continue\./);
  assert.doesNotMatch(component, /Your sign-in changed\. Reload support to continue\./);
  assert.match(conversation, /staff \? "Needs a reply" : "Waiting for Cosign"/);
  assert.match(conversation, /staff \? "Waiting for requester" : "Waiting for you"/);
  assert.match(conversation, /This case changed\. Review the latest messages before replying\./);
  assert.match(conversation, /placeholder="Write a reply\."/);
  assert.doesNotMatch(conversation, /Write a clear, private reply\./);
});

test("support error and helper styles remain readable on narrow screens", () => {
  assert.match(styles, /\.fieldHint\s*\{[\s\S]*?color: var\(--support-muted\)/);
  assert.match(styles, /\.listError\s*\{[\s\S]*?background: var\(--support-error-bg\)/);
  assert.match(styles, /@media \(max-width: 520px\)[\s\S]*?\.listError\s*\{[\s\S]*?flex-direction: column/);
  const privacyRule = styles.match(/\.support :global\(\.support-center__privacy\)\s*\{([^}]*)\}/)?.[1] ?? "";
  assert.match(privacyRule, /border-left:/);
  assert.match(privacyRule, /font-size: 12px/);
  const mobileStyles = styles.slice(styles.indexOf("@media (max-width: 520px)"));
  assert.match(mobileStyles, /\.support :global\(\.support-center__privacy\)\s*\{[\s\S]*?flex-direction: column/);
});
