import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const conversation = read("../src/components/deals/deal-conversation.tsx");
const creatorPage = read("../src/app/deals/[id]/messages/page.tsx");
const brandPage = read("../src/app/brand/inbox/[id]/page.tsx");

test("deal composer state is isolated when the owner, workspace, or deal changes", () => {
  assert.match(creatorPage, /<DealConversation key=\{`\$\{data\.user\.id\.toLowerCase\(\)\}:\$\{id\.toLowerCase\(\)\}`\}/);
  assert.match(brandPage, /<DealConversation key=\{`\$\{data\.user\.id\.toLowerCase\(\)\}:\$\{selected\.id\.toLowerCase\(\)\}:\$\{id\.toLowerCase\(\)\}`\}/);
  const routeReset = conversation.match(/useEffect\(\(\) => \{\s*accessLostRef\.current = false;([\s\S]*?)\}, \[routeKey\]\);/)?.[1];
  assert.ok(routeReset, "route changes reset the conversation state");
  for (const setter of ["setMessages([])", "setBody(\"\")", "setPending(false)", "setBusy(false)",
    "setMessagePreview(null)", "setNotice(\"\")", "setLoadingMore(false)", "setOpenedNotice(null)"]) {
    assert.ok(routeReset.includes(setter), `${setter} is reset on route change`);
  }
});

test("late sends and pagination results cannot overwrite a different deal route", () => {
  const send = conversation.match(/async function send\(retry: boolean\) \{([\s\S]*?)\n  \}\n\n  const readOnly/)?.[1];
  assert.ok(send, "send handler exists");
  assert.match(send, /const requestedRouteKey = routeKey;/);
  assert.match(send, /const ownerRead = ownerFence\.current\.begin\(expectedOwnerId\);\s*if \(!ownerRead \|\| accessLostRef\.current\) return;/);
  assert.match(send, /await session\.(?:retryPending\(\)|sendNew\(dealId, body\))[\s\S]*?currentRouteKey\.current !== requestedRouteKey\s*\|\| !ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)/);
  assert.match(send, /catch \(cause\) \{\s*if \(currentRouteKey\.current !== requestedRouteKey\s*\|\| !ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)\) return;/);
  assert.match(send, /await session\.confirmPendingByRead\(\);\s*if \(currentRouteKey\.current !== requestedRouteKey\s*\|\| !ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)\) return;/);
  const afterSend = conversation.match(/async function refreshConfirmedMessage\([^\n]+\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(afterSend, /await refresh\(true\);\s*\} catch \{\s*if \(currentRouteKey\.current === requestedRouteKey\s*&& ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)\)/);
  assert.match(conversation, /const confirmed = await session\.confirmPendingByRead\(\);\s*if \(!isCurrent\(\)\) return;/);
  assert.match(send, /finally \{\s*if \(sendLockRef\.current\?\.token === sendToken\) sendLockRef\.current = null;\s*if \(currentRouteKey\.current === requestedRouteKey\s*&& ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)\) setBusy\(false\);/);

  const loadMore = conversation.match(/async function loadMore\(\) \{([\s\S]*?)\n  \}\n\n  async function reloadHistory/)?.[1];
  assert.ok(loadMore, "pagination handler exists");
  assert.match(loadMore, /const ownerRead = ownerFence\.current\.begin\(expectedOwnerId\);/);
  assert.match(loadMore, /if \(olderLockRef\.current\?\.token !== token \|\| currentRouteKey\.current !== requestedRouteKey\s*\|\| !ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)\) return;/);
  assert.match(loadMore, /catch \(cause\) \{\s*if \(olderLockRef\.current\?\.token === token && currentRouteKey\.current === requestedRouteKey\s*&& ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)\) \{\s*if \(lostConversationAccess\(cause\)\) clearRevokedConversation\(\);\s*else setOlderLoadError\(true\);/);
  assert.match(loadMore, /finally \{\s*if \(olderLockRef\.current\?\.token === token\) \{\s*olderLockRef\.current = null;\s*if \(currentRouteKey\.current === requestedRouteKey\s*&& ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)\) setLoadingMore\(false\);/);
});

test("auth changes clear private conversation state and prevent old-owner rendering", () => {
  const auth = conversation.match(/client\.auth\.onAuthStateChange\(\(_event, session\) => \{([\s\S]*?)\n    \}\);/)?.[1] ?? "";
  assert.match(auth, /ownerFence\.current\.setOwner\(session\?\.user\.id \?\? null\)/);
  assert.match(auth, /refreshGeneration\.current\+\+;[\s\S]*?stageRefreshGeneration\.current\+\+;/);
  for (const setter of ["setMessages([])", "setBody(\"\")", "setPending(false)",
    "setMessagePreview(null)", "setNotice(\"\")", "setCursor(null)", "setOpenedNotice(null)"]) {
    assert.ok(auth.includes(setter), `${setter} clears on sign-out or account switch`);
  }
  assert.match(conversation, /conversationAvailable = authMatchesOwner && !accessLost/);
  assert.match(conversation, /conversationAvailable && loadState === "ready"/);
  assert.match(conversation, /authMatchesOwner !== true \? authSessionOwnerId !== undefined && <p/);
  assert.match(conversation, /This conversation belongs to a different signed-in account\./);
});
