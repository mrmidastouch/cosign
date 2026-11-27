import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { isBrandInboxAccessError } from "../src/lib/brand-inbox-refresh.ts";
import { refreshLoadedPages } from "../src/lib/refresh-loaded-pages.ts";

const inbox = await readFile(new URL(
  "../src/components/brand/brand-private-inbox.tsx", import.meta.url,
), "utf8");
const styles = await readFile(new URL(
  "../src/components/brand/brand-private-inbox.module.css", import.meta.url,
), "utf8");
const page = await readFile(new URL(
  "../src/app/brand/inbox/page.tsx", import.meta.url,
), "utf8");
const conversationPage = await readFile(new URL(
  "../src/app/brand/inbox/[id]/page.tsx", import.meta.url,
), "utf8");
const conversation = await readFile(new URL(
  "../src/components/deals/deal-conversation.tsx", import.meta.url,
), "utf8");
const workflowStyles = await readFile(new URL(
  "../src/components/brand/brand-inbox-workflows.module.css", import.meta.url,
), "utf8");

test("workspace switches hide and clear the previous inbox and room results", () => {
  assert.match(page, /<BrandPrivateInbox key=\{`\$\{data\.user\.id\}:\$\{selected\.id\}`\} appearance=\{appearance\} userId=\{data\.user\.id\}/);
  assert.match(inbox, /if \(workspaceScope\.current === workspaceId\) return;\s*clearInboxData\(\);\s*workspaceScope\.current = workspaceId;\s*setDataWorkspaceId\(workspaceId\)/);
  const reset = inbox.match(/const clearInboxData = useCallback\(\(\) => \{([\s\S]*?)\n  \}, \[roomReady\]\);/)?.[1] ?? "";
  assert.match(reset, /generation\.current\+\+;\s*roomGeneration\.current\+\+;/);
  assert.match(reset, /readableWorkspace\.current = null;\s*setDataWorkspaceId\(""\)/);
  assert.match(reset, /setRows\(\[\]\);[\s\S]*?setCursor\(null\);[\s\S]*?setRooms\(\[\]\);[\s\S]*?setRoomCursor\(null\);[\s\S]*?setQuery\(""\);[\s\S]*?setSearch\(""\);/);
  assert.match(inbox, /const visibleRows = currentWorkspace \? rows : \[\]/);
  assert.match(inbox, /const visibleRooms = currentWorkspace \? rooms : \[\]/);
  assert.match(inbox, /aria-busy=\{!accessUnavailable && \(!currentWorkspace \|\| state === "loading"/);
});

test("auth owner changes invalidate pending reads and clear private inbox data", () => {
  const authScope = inbox.match(/useEffect\(\(\) => \{([\s\S]*?)\n  \}, \[clearInboxData, client, normalizedUserId, workspaceId\]\);/)?.[1] ?? "";
  assert.match(authScope, /client\.auth\.onAuthStateChange/);
  assert.match(authScope, /client\.auth\.getUser\(\)/);
  assert.match(authScope, /actualOwnerId !== normalizedUserId \|\| actualOwnerId !== sessionOwnerId/);
  assert.match(authScope, /const clearOwnerData = \(\) => \{\s*ownerValidationGeneration\+\+;\s*clearInboxData\(\);\s*setVerifiedOwnerId\(null\);/);
  assert.match(authScope, /if \(nextOwnerId !== normalizedUserId\)[\s\S]*?setOwnerSessionState\("unavailable"\)/);
  assert.match(inbox, /const currentOwner = ownerSessionState === "ready" && verifiedOwnerId === normalizedUserId/);
  assert.match(inbox, /const currentWorkspace = currentOwner && dataWorkspaceId === workspaceId/);
  assert.match(inbox, /if \(!currentOwner\) return;[\s\S]*?withOwner\(\(ownerClient\) => listBrandPrivateInbox\(ownerClient, workspaceId\)\)/);
  assert.match(inbox, /if \(!roomReady \|\| !currentOwner\) return;[\s\S]*?withOwner\(\(ownerClient\) => listBrandCampaignRoomLinks\(ownerClient, workspaceId\)\)/);
  assert.match(inbox, /await client\.auth\.getSession\(\)[\s\S]*?session\?\.user\.id\.toLowerCase\(\) !== normalizedUserId[\s\S]*?return read\(createOwnerAccessClient\(session\.access_token\)\)/);
  assert.match(inbox, /Sign in again to view these conversations\./);
});

test("search applies to loaded conversations and rooms, and clearing restores focus", () => {
  assert.match(inbox, /<form className="brand-inbox__search" role="search" onSubmit=\{applySearch\}>/);
  assert.match(inbox, /Search loaded inbox/);
  assert.match(inbox, /row\.campaign_title \?\? "", row\.creator_display_name, row\.creator_handle \?\? "",[\s\S]*?row\.last_message_preview/);
  assert.match(inbox, /\(room\.title \?\? ""\)\.toLocaleLowerCase\(\)\.includes\(normalizedSearch\)/);
  assert.match(inbox, /function clearSearch\(\)[\s\S]*?setQuery\(""\);[\s\S]*?setSearch\(""\);[\s\S]*?searchInputRef\.current\?\.focus\(\)/);
  assert.match(inbox, /No loaded conversations or rooms match this search\./);
  assert.match(inbox, /id="brand-inbox-search-scope"[^>]*>\s*Only loaded conversations and campaign rooms are included\./);
  assert.match(inbox, /aria-describedby=\{query\.trim\(\) !== search\s*\? "brand-inbox-search-scope brand-inbox-search-pending"\s*: "brand-inbox-search-scope"\}/);
  assert.match(inbox, /id="brand-inbox-search-pending"[^>]*>\s*Search to apply changes\./);
});

test("manual refresh retains current results and ignores stale responses", () => {
  const refreshInbox = inbox.match(/async function refreshInbox\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  const refreshRooms = inbox.match(/async function refreshRooms\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(refreshInbox, /const current = \+\+generation\.current/);
  assert.match(refreshInbox, /refreshLoadedPages<BrandPrivateInboxRow, BrandInboxCursor>\(\s*inboxRead\.current\.pages/);
  assert.match(refreshInbox, /if \(!page \|\| current !== generation\.current\) return;\s*setRows\(page\.items\);\s*setCursor\(page\.nextCursor\)/);
  assert.match(refreshInbox, /setState\(rows\.length > 0 \? "refresh_error" : "error"\)/);
  assert.match(refreshRooms, /const current = \+\+roomGeneration\.current/);
  assert.match(refreshRooms, /refreshLoadedPages<BrandCampaignRoomLink, BrandCampaignCursor>\(\s*roomRead\.current\.pages/);
  assert.match(refreshRooms, /if \(!page \|\| current !== roomGeneration\.current\) return;\s*setRooms\(page\.items\);\s*setRoomCursor\(page\.nextCursor\)/);
  assert.match(refreshRooms, /setRoomState\(rooms\.length > 0 \? "refresh_error" : "error"\)/);
  assert.match(inbox, /Showing the last loaded results\./);
  assert.match(inbox, /aria-busy=\{state === "refreshing" \|\| roomState === "refreshing"\}/);
});

test("Inbox pagination and refresh share a lock and clear both lists on explicit access loss", () => {
  for (const [operation, prefix, generation, state] of [
    ["loadMore", "inboxRead", "generation", "setState"],
    ["refreshInbox", "inboxRead", "generation", "setState"],
    ["loadMoreRooms", "roomRead", "roomGeneration", "setRoomState"],
    ["refreshRooms", "roomRead", "roomGeneration", "setRoomState"],
  ]) {
    const handler = inbox.match(new RegExp("async function " + operation + "\\(\\) \\{([\\s\\S]*?)\\n  \\}"))?.[1] ?? "";
    assert.match(handler, new RegExp(prefix + "\\.current\\.pending\\) return;"));
    assert.match(handler, new RegExp("const current = \\+\\+" + generation + "\\.current;\\s*" + prefix + "\\.current\\.pending = true;"));
    assert.match(handler, new RegExp("if \\(current === " + generation + "\\.current && !clearDeniedAccess\\(error\\)\\) " + state));
    assert.match(handler, new RegExp("if \\(current === " + generation + "\\.current\\) " + prefix + "\\.current\\.pending = false;"));
  }
  assert.match(inbox, /const clearDeniedAccess = useCallback\(\(error: unknown\): boolean => \{[\s\S]*?clearInboxData\(\);\s*setVerifiedOwnerId\(null\);\s*setOwnerSessionState/);
  assert.match(inbox, /ownerSessionState === "workspace_unavailable"[\s\S]*?You no longer have access to this inbox/);
});

test("a head refresh replaces old rows with the reread depth and a fresh cursor", async () => {
  const calls = [];
  const pages = new Map([
    [null, { items: ["new", "first"], nextCursor: "second" }],
    ["second", { items: ["first", "older"], nextCursor: "after-refreshed-window" }],
  ]);
  const result = await refreshLoadedPages(2, async (before) => {
    calls.push(before);
    return pages.get(before);
  }, (item) => item, () => true);
  assert.deepEqual(calls, [null, "second"]);
  assert.deepEqual(result, {
    items: ["new", "first", "older"],
    nextCursor: "after-refreshed-window",
  });
});

test("refresh stops at the authorized end of the list or after owner invalidation", async () => {
  let calls = 0;
  assert.deepEqual(await refreshLoadedPages(3, async () => {
    calls++;
    return { items: ["still-visible"], nextCursor: null };
  }, (item) => item, () => true), { items: ["still-visible"], nextCursor: null });
  assert.equal(calls, 1);

  let current = true;
  const switched = await refreshLoadedPages(3, async () => {
    calls++;
    current = false;
    return { items: ["old-owner"], nextCursor: "more" };
  }, (item) => item, () => current);
  assert.equal(switched, null);
  assert.equal(calls, 2);
});

test("later page failures reject the whole refresh and distinguish access denial", async () => {
  for (const error of [{ code: "42501" }, { code: "PGRST301" }, { code: "503" }]) {
    await assert.rejects(refreshLoadedPages(2, async (before) => {
      if (before === null) return { items: ["head"], nextCursor: "second" };
      throw error;
    }, (item) => item, () => true), (cause) => cause === error);
  }
  assert.equal(isBrandInboxAccessError({ code: "42501" }), true);
  assert.equal(isBrandInboxAccessError({ code: "PGRST301" }), true);
  assert.equal(isBrandInboxAccessError({ code: "503" }), false);
  assert.equal(isBrandInboxAccessError(new TypeError("Network unavailable")), false);
});

test("inbox refreshes owner-scoped results after messages and app return", () => {
  assert.match(inbox, /subscribeToMyNotificationChanges\(client, userId, schedule, schedule\)/);
  assert.match(inbox, /const stopFallbackPoll = startVisibleOnlineRefreshPoll\(schedule\)/,
    "visible/online polling recovers the thread and room lists after a missed Realtime invalidation");
  assert.match(inbox, /unsubscribe\(\);\s*stopFallbackPoll\(\);/,
    "the fallback timer is removed when the owner-scoped inbox route unmounts");
  assert.match(inbox, /if \(!currentOwner\) \{\s*return \(\) => \{\s*active = false;\s*\};\s*\}\s*const unsubscribe = subscribeToMyNotificationChanges/);
  assert.match(inbox, /\}, \[client, currentOwner, userId\]\);/);
  assert.match(inbox, /window\.addEventListener\("focus", schedule\)/);
  assert.match(inbox, /window\.addEventListener\("pageshow", schedule\)/);
  assert.match(inbox, /window\.addEventListener\("online", schedule\)/);
  assert.match(inbox, /document\.visibilityState !== "visible"/);
  assert.match(inbox, /refreshVisibleData\.current\(\)/);
  assert.match(inbox, /void refreshInbox\(\);\s*if \(roomReady\) void refreshRooms\(\)/);
  assert.match(inbox, /unsubscribe\(\);[\s\S]*?removeEventListener\("focus", schedule\)[\s\S]*?removeEventListener\("online", schedule\)/);
  assert.match(inbox, /listBrandPrivateInbox\(ownerClient, workspaceId\)/);
  assert.match(inbox, /listBrandCampaignRoomLinks\(ownerClient, workspaceId\)/);
  assert.doesNotMatch(inbox, /listBrandCampaignSummaries/);
  assert.doesNotMatch(inbox, /\.from\(["']deal_private_messages["']\)/);
});

test("private threads link to the same workspace campaign room", () => {
  assert.match(conversationPage, /campaignRoomHref=\{`\/brand\/inbox\/room\/\$\{encodeURIComponent\(context\.campaignId\)\}\?workspace=\$\{encodeURIComponent\(selected\.id\)\}`\}/);
  assert.match(conversation, /campaignRoomHref\?: string/);
  assert.match(conversation, /campaignRoomHref && <Link className="deal-chat__campaign-room" href=\{campaignRoomHref\}>\s*Campaign room/);
  assert.match(workflowStyles, /a\.deal-chat__campaign-room\)\s*\{[^}]*white-space: nowrap/);
  assert.match(workflowStyles, /@media \(max-width: 420px\)[\s\S]*?a\.deal-chat__campaign-room\)\s*\{[^}]*padding-inline:/);
});

test("pagination failures are announced and retries identify their list", () => {
  assert.match(inbox, /id="brand-inbox-more-error" className="brand-inbox__more-error" role="alert"/);
  assert.match(inbox, /aria-describedby=\{state === "more_error" \? "brand-inbox-more-error" : undefined\}/);
  assert.match(inbox, /id="brand-inbox-rooms-more-error" className="brand-inbox__more-error" role="alert"/);
  assert.match(inbox, /aria-describedby=\{roomState === "more_error" \? "brand-inbox-rooms-more-error" : undefined\}/);
  assert.match(styles, /@media \(max-width: 560px\)[\s\S]*?\.brand-inbox__controls\)\s*\{[^}]*grid-template-columns:\s*1fr/);
  assert.match(styles, /@media \(max-width: 560px\)[\s\S]*?\.brand-inbox__refresh\)\s*\{[^}]*width:\s*100%/);
});

test("campaign context is the section heading and the list avoids a second format-group layer", () => {
  assert.match(inbox, /const campaignGroups = kinds\.flatMap/);
  assert.match(inbox, /key=\{campaignId\} className=\{`brand-inbox__campaign brand-inbox__campaign--\$\{key\}`\}/);
  assert.match(inbox, /<h2 id=\{`brand-inbox-campaign-\$\{campaignId\}`\} title=\{campaignTitle\}>\{campaignTitle\}<\/h2>/);
  assert.doesNotMatch(inbox, /brand-inbox__group-heading|brand-inbox__group-count|campaigns shown/);
  assert.match(inbox, /<span className="brand-inbox__context">Campaign room<\/span>[\s\S]*?<strong>Brief, announcements, and group chat<\/strong>/);
  assert.doesNotMatch(inbox, /<span className="brand-inbox__preview">Brief, announcements, and group chat<\/span>/);
});

test("each private thread presents stage, available action, preview, and activity date once", () => {
  assert.match(inbox, /<span className="brand-inbox__identity-line">[\s\S]*?<strong>\{row\.creator_display_name\}<\/strong>[\s\S]*?<time className="brand-inbox__activity"/);
  assert.match(inbox, /<span className="brand-inbox__stage" data-stage=\{row\.deal_stage\}>/);
  assert.match(inbox, /<span className="visually-hidden">Next action: <\/span>\{nextActions\[row\.deal_stage\]\}/);
  assert.match(inbox, /row\.last_message_sender_role === "brand" \? "You" : "Creator"/);
  assert.doesNotMatch(inbox, /<span>\{row\.last_message_at \? "Last message" : "Started"\}<\/span>/);
  assert.match(styles, /\.brand-inbox__identity-line\) \{[\s\S]*?display: flex/);
  assert.match(styles, /@media \(max-width: 560px\)[\s\S]*?grid-template-columns: 39px minmax\(0, 1fr\)/);
  assert.match(styles, /@media \(max-width: 560px\)[\s\S]*?\.brand-inbox__next\) \{ white-space: normal; \}/);
});

test("the inbox remains read-only and uses its membership-scoped reader", () => {
  assert.match(inbox, /listBrandPrivateInbox\(ownerClient, workspaceId/);
  assert.doesNotMatch(inbox, /listBrand(?:PrivateInbox|CampaignSummaries)\(client,/);
  assert.doesNotMatch(inbox, /sendBrandPrivate|insert\(|\.update\(|\.delete\(/);
});
