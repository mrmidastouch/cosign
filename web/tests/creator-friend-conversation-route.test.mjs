import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const conversation = read("../src/components/community/creator-friend-conversation.tsx");
const page = read("../src/app/app/creator/community/friends/[profileId]/messages/page.tsx");
const send = conversation.match(/async function send\(retry: boolean\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";

test("friend conversation state remounts for a different owner, thread, or friend", () => {
  assert.match(page, /<CreatorFriendConversation key=\{`\$\{user\.id\.toLowerCase\(\)\}:\$\{thread\.thread_id\.toLowerCase\(\)\}:\$\{thread\.profile_id\.toLowerCase\(\)\}`\}/);
  assert.match(conversation, /const conversationKey = `\$\{userId\.toLowerCase\(\)\}:\$\{threadId\.toLowerCase\(\)\}:\$\{friend\.profileId\.toLowerCase\(\)\}`;/);
  assert.match(conversation, /activeConversationKeyRef\.current = conversationKey;/);
});

test("late friend message loads, sends, refreshes, and retries cannot overwrite a new conversation", () => {
  assert.match(conversation, /activeConversationKeyRef\.current === conversationKey\s*&& ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)/);
  const loadMore = conversation.match(/async function loadMore\(\) \{([\s\S]*?)\n  \}\n\n  async function send/)?.[1];
  assert.ok(loadMore, "pagination handler exists");
  assert.match(loadMore, /await withBoardReadTimeout\(runWithOwnerAccess[\s\S]*?if \(olderLockRef\.current\?\.token !== token \|\| !canUpdateConversation\(ownerRead\)\) return;\s*const merged/);
  assert.match(loadMore, /catch \(cause\) \{\s*if \(olderLockRef\.current\?\.token !== token \|\| !canUpdateConversation\(ownerRead\)\) return;/);
  assert.match(loadMore, /finally \{\s*if \(olderLockRef\.current\?\.token === token\) \{\s*olderLockRef\.current = null;\s*if \(canUpdateConversation\(ownerRead\)\) setLoadingMore\(false\);/);

  assert.ok(send, "send handler exists");
  assert.match(send, /await sendRequest;\s*if \(!canUpdateConversation\(ownerRead\)\) return;/);
  assert.match(send, /await refresh\(\);\s*if \(!canUpdateConversation\(ownerRead\)\) return;/);

  assert.match(conversation, /if \(canUpdateConversation\(ownerRead\)\) setNotice\(""\);/);
  assert.match(conversation, /if \(canUpdateConversation\(ownerRead\)\) setRefreshing\(false\);/);
  assert.match(conversation, /if \(canUpdateConversation\(ownerRead\)\) updateLoadState\("error"\);/);
});

test("friend chat refreshes after its private Realtime subscription is ready and recovers while visible", () => {
  const refresh = conversation.match(/const refresh = useCallback\(async \(\) => \{([\s\S]*?)\n  \}, \[/)?.[1];
  assert.ok(refresh, "history refresh callback exists");
  assert.match(refresh, /setStale\(false\);\s*updateLoadState\("ready"\);/,
    "a successful Realtime or foreground history refresh must recover the transcript after an initial load error");
  assert.match(conversation, /subscribeToMyNotificationChanges\(\s*client, userId, refreshVisibleThread, refreshVisibleThread,\s*refreshVisibleThread,/);
  assert.match(conversation, /const fallbackTimer = window\.setInterval\([\s\S]*?\}, 15000\)/);
  assert.match(conversation, /document\.addEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(conversation, /window\.addEventListener\("online", refreshVisibleThread\)/);
  assert.match(conversation, /navigator\.onLine === false \|\| debounceTimer !== null/);
  assert.match(conversation, /document\.hasFocus\(\) !== false[\s\S]*?navigator\.onLine !== false/);
  assert.match(conversation, /window\.removeEventListener\("online", refreshVisibleThread\)/);
  assert.match(conversation, /unsubscribe\(\);/);
});

test("a new or retried friend message scrolls into the transcript viewport", () => {
  assert.match(conversation, /const mainRef = useRef<HTMLElement>\(null\);/);
  assert.match(conversation, /<main ref=\{mainRef\} className="friend-chat__main"/);
  const scrollEffect = conversation.match(/useEffect\(\(\) => \{\s*if \(!messagePreview\) return;([\s\S]*?)\}, \[messagePreview\]\);/)?.[1];
  assert.ok(scrollEffect, "message preview changes trigger a scroll into view");
  assert.match(scrollEffect, /const transcript = mainRef\.current;/);
  assert.match(scrollEffect, /transcript\.scrollTo\(\{\s*top: transcript\.scrollHeight,/);
  assert.match(scrollEffect, /prefers-reduced-motion: reduce/);
  assert.ok(send, "send handler exists");
  assert.match(send, /setMessagePreview\(\{[\s\S]*?status: "sending"[\s\S]*?\}\);[\s\S]*?const sendRequest/);
});

test("a denied friend chat hides private content and remains closed to late responses", () => {
  assert.match(conversation, /loadStateRef\.current !== "unavailable"\s*&& activeConversationKeyRef/);
  assert.match(conversation, /if \(!isAccessDenied\(cause\)\) throw cause;\s*revokeConversationAccess\(\)/);
  assert.match(conversation, /if \(isAccessDenied\(cause\)\) revokeConversationAccess\(\)/);
  assert.match(send, /if \(isAccessDenied\(cause\)\) \{\s*revokeConversationAccess\(\);\s*return;/);
  const unavailable = conversation.split('if (conversationUnavailable) return')[1]?.split('const initials')[0];
  assert.match(unavailable, /no longer available/);
  assert.doesNotMatch(unavailable, /friend\.(displayName|portraitUrl|profileId)|friend-chat__bottom|friend-chat__messages/);
});
