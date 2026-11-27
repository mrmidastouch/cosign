import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { canSubmitDealMessage } from "../src/lib/deal-message-composer.ts";

const conversation = await readFile(new URL(
  "../src/components/deals/deal-conversation.tsx", import.meta.url,
), "utf8");
const globalStyles = await readFile(new URL(
  "../src/app/globals.css", import.meta.url,
), "utf8");

test("conversation loading, failure, and empty states are announced clearly", () => {
  assert.match(conversation, /aria-busy=\{authSessionOwnerId === undefined \|\| \(conversationAvailable && loadState === "loading"\)\}/);
  assert.match(conversation, /Loading conversation…<\/p>/);
  assert.match(conversation, /className="deal-chat__status" role="status" aria-live="polite"/);
  assert.match(conversation, /This conversation could not load\.[\s\S]*?Try again/);
  assert.match(conversation, /No messages yet\. Send a message to start the conversation\./);
  assert.match(conversation, /No messages in this conversation\./);
});

test("older-page failures keep an explicit, accessible retry action", () => {
  assert.match(conversation, /Older messages could not load\.[\s\S]*?aria-label="Retry loading older messages"/);
  assert.match(conversation, /aria-label=\{loadingMore \? "Loading older messages" : "Load older messages"\}/);
  assert.match(conversation, /aria-busy=\{loadingMore\}/);
});

test("composer controls expose their label, length limit, and send state", () => {
  assert.match(conversation, /role="heading" aria-level=\{1\}/);
  assert.match(conversation, /aria-label=\{backLabel \|\| "Back to conversations"\}/,
    "conversation routes can provide a contextual back label while retaining a default");
  assert.match(conversation, /htmlFor="deal-chat-body" className="visually-hidden">Message/);
  assert.match(conversation, /aria-describedby="deal-chat-message-limit"/);
  assert.match(conversation, /Messages can contain up to 4,000 characters\./);
  assert.match(conversation, /<form aria-busy=\{busy\}/);
});

test("typed message text stays visible and submits through the composer", () => {
  assert.match(conversation, /<textarea id="deal-chat-body" value=\{body\}/);
  assert.doesNotMatch(conversation, /maxLength=\{4000\}/);
  assert.match(conversation, /onChange=\{\(event\) => \{\s*const value = limitDealMessageInput\(event\.target\.value\);\s*setBody\(value\);/);
  assert.match(conversation, /window\.sessionStorage\.setItem\(draftKey, value\)/);
  assert.match(conversation, /disabled=\{pending \|\| busy\}/,
    "typing stays enabled except while sending or retrying a pinned message");
  assert.match(conversation, /<form aria-busy=\{busy\}\s*onSubmit=\{\(event\) => \{ event\.preventDefault\(\); void send\(pending\); \}\}/);
  assert.match(conversation, /disabled=\{!canSubmitDealMessage\(body, pending, busy\)\}/,
    "the Send state is derived from the same controlled draft shown in the textarea");
  assert.match(conversation, /: pending \? "Retry same message" : "Send"/);
  assert.match(conversation, /await session\.(?:retryPending\(\)|sendNew\(dealId, body\))/);
  assert.match(conversation, /setMessagePreview\(\{\s*messageId: retryAttempt\?\.messageId \?\? null,\s*body: messageBody,\s*status: "sending"/);
  assert.match(globalStyles, /\.deal-chat__bottom textarea\s*\{[^}]*color: var\(--chat-ink\)/s,
    "the typed draft uses the conversation's readable foreground color");
});

test("composer enables Send for visible text, ignores whitespace, and preserves explicit retry", () => {
  assert.equal(canSubmitDealMessage("", false, false), false, "empty draft stays disabled");
  assert.equal(canSubmitDealMessage("  \n  ", false, false), false, "whitespace-only draft stays disabled");
  assert.equal(canSubmitDealMessage("Hello Brand", false, false), true,
    "a visible typed draft enables Send");
  assert.equal(canSubmitDealMessage("", true, false), true,
    "a pinned retry remains actionable even though the original draft field is locked");
  assert.equal(canSubmitDealMessage("Hello Brand", false, true), false,
    "a second send is blocked while a request is in flight");
});

test("a confirmed send with stale history offers a direct refresh action", () => {
  assert.match(conversation, /Message sent, but the conversation could not refresh\./);
  assert.match(conversation, /historyRefreshFailed && <button type="button" disabled=\{refreshingHistory\}[\s\S]*?Refresh conversation/);
  assert.match(conversation, /await refresh\(true\);\s*if \(currentRouteKey\.current === requestedRouteKey\s*&& ownerFence\.current\.isCurrent\(ownerRead, expectedOwnerId\)\) setNotice\(""\);/);
});

test("a sending message stays visible while history catches up", () => {
  assert.match(conversation, /type MessagePreview = \{[\s\S]*?status: "sending" \| "checking" \| "unconfirmed" \| "sent"/);
  assert.match(conversation, /setMessagePreview\(messagesRef\.current\.some\(\(message\) => message\.message_id === messageId\)\s*\? null : \{ messageId, body: messageBody, status: "sent" \}\)/);
  assert.match(conversation, /page\.messages\.some\(\(message\) => message\.message_id === current\.messageId\)\s*\? null : current/);
  assert.match(conversation, /Your message, \$\{messagePreview\.status/);
  assert.match(conversation, /messages\.length === 0 && !messagePreview/);
  assert.match(conversation, /deal-chat__message--local/);
});

test("deal messages can send while history is unavailable and stay visible during sync", () => {
  const send = conversation.match(/async function send\(retry: boolean\) \{([\s\S]*?)\n  \}/)?.[1];
  assert.ok(send, "deal composer send handler exists");
  assert.match(send, /if \(busy \|\| sendLockRef\.current\?\.routeKey === requestedRouteKey\) return/);
  assert.match(send, /sendLockRef\.current = \{ routeKey: requestedRouteKey, token: sendToken \};[\s\S]*?setBusy\(true\)/);
  assert.match(send, /if \(sendLockRef\.current\?\.token === sendToken\) sendLockRef\.current = null/);
  assert.doesNotMatch(send, /loadState/);
  const keyHandler = conversation.match(/onKeyDown=\{\(event\) => \{([\s\S]*?)\}\}\s*onChange=/)?.[1];
  assert.ok(keyHandler, "deal composer has a keyboard send handler");
  assert.doesNotMatch(keyHandler, /loadState/);
  assert.match(conversation, /disabled=\{!canSubmitDealMessage\(body, pending, busy\)\}/);
  assert.match(conversation, /loadState !== "ready" && messagePreview && <ol[\s\S]*?deal-chat__message--local/);
  assert.match(conversation, /<form aria-busy=\{busy\}/);
  assert.match(conversation, /setBody\(value\);\s*try \{\s*if \(value\) window\.sessionStorage\.setItem\(draftKey, value\)/);
  assert.match(conversation, /pending \? "Retry same message" : "Send"/);
});

test("the latest conversation stays in view for first load, optimistic sends, and live messages", () => {
  assert.match(conversation, /const messageEndRef = useRef<HTMLDivElement>\(null\)/);
  assert.match(conversation, /const pendingScrollRef = useRef<ScrollBehavior \| null>\(null\)/);
  assert.match(conversation, /if \(existingMessages\.length === 0 && page\.messages\.length > 0\) \{\s*pendingScrollRef\.current = "auto";/);
  assert.match(conversation, /else if \(hasNewMessages && isNearLatest\) \{\s*pendingScrollRef\.current = "smooth";/);
  assert.match(conversation, /messageEndRef\.current\?\.scrollIntoView\(\{ behavior, block: "end" \}\)/);
  assert.match(conversation, /status: "sending",\s*\}\);\s*pendingScrollRef\.current = "smooth"/);
  assert.match(conversation, /<div ref=\{messageEndRef\} aria-hidden="true" \/>/);
});
