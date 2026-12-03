import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const community = readFileSync(new URL("../src/components/community/creator-community.tsx", import.meta.url), "utf8");
const circles = readFileSync(new URL("../src/components/community/creator-circles.tsx", import.meta.url), "utf8");
const friendConversation = readFileSync(new URL("../src/components/community/creator-friend-conversation.tsx", import.meta.url), "utf8");
const communityStyles = readFileSync(new URL("../src/components/community/community.module.css", import.meta.url), "utf8");

test("creator search keeps retry available and clears stale matches when the query changes", () => {
  assert.match(community, /searchState === "error"[\s\S]*?role="alert"[\s\S]*?Try again/);
  assert.match(community, /onClick=\{\(\) => void searchCreators\(\)\}/);
  assert.match(community, /setSearchState\("idle"\); setSearchMessage\(""\); setFound\(null\); setFoundPortrait\(null\)/);
  assert.match(community, /Your contacts aren’t uploaded\./);
});

test("Circle access and room errors render retry controls before null-data loading states", () => {
  assert.ok(circles.indexOf('if (loadState === "error")') < circles.indexOf('if (loadState === "loading" || !access'));
  assert.ok(circles.indexOf('if (roomState === "error")') < circles.indexOf('if (roomState === "loading" || !room)'));
  assert.match(circles, /Circle access and invitations could not load\.[\s\S]*?Try again/);
  assert.match(circles, /This Circle room could not load\.[\s\S]*?Try again/);
  assert.match(circles, /access\.configuration_available && <div className="circle-access__track" role="progressbar"/);
});

test("Circle message paging cannot append another channel's messages and empty channels are explained", () => {
  assert.match(circles, /const messageGeneration = useRef\(0\)/);
  assert.match(circles, /if \(messageGeneration\.current !== current \|\| !ownerFence\.current\.isCurrent\(ownerRead\)\) return;/);
  assert.match(circles, /No active channels\.[\s\S]*?A Circle manager can add one\./);
  assert.match(circles, /No messages yet\.[\s\S]*?Send the first message\./);
  assert.doesNotMatch(circles, /Push delivery is not connected\./);
});

test("Circle members can invite only when the owner enables member invitations", () => {
  assert.match(circles, /const canInvite = Boolean\(role\)[\s\S]*?canManage \|\| room\.invite_policy === "members"/);
  assert.match(circles, /\{canInvite && <form className="circle-invite-form"/);
  assert.match(circles, /value=\{inviteHandle\} disabled=\{inviteSearching \|\| busy \|\| retryPending\}/);
  assert.match(circles, /setInviteMessage\(""\); setInviteMessageIsError\(false\)/);
  assert.match(circles, /inviteMessageIsError \? "alert" : "status"/);
});

test("community action results announce failures as alerts and confirmations as status", () => {
  assert.match(community, /role=\{actionMessageIsError \? "alert" : "status"\}/);
  assert.match(community, /role=\{messageIsError \? "alert" : "status"\}/);
  assert.match(circles, /role=\{noticeIsError \? "alert" : "status"\}/);
  assert.match(circles, /aria-busy=\{messageState === "loading" \|\| loadingOlder\}/);
});

test("friend chat sends with Enter on desktop while preserving touch-keyboard newlines", () => {
  assert.match(friendConversation, /event\.key !== "Enter" \|\| event\.shiftKey \|\| event\.repeat/);
  assert.match(friendConversation, /event\.nativeEvent\.isComposing/);
  assert.match(friendConversation, /window\.matchMedia\("\(pointer: coarse\)"\)\.matches/);
  assert.match(friendConversation, /event\.preventDefault\(\);\s*void send\(pending\);/);
  assert.match(friendConversation, /Enter to send · Shift\+Enter for a new line/);
  assert.match(communityStyles, /@media \(pointer: fine\)[\s\S]*?friend-chat__keyboard-hint/);
});

test("friend chat keeps the typed draft visible and submits a local sending preview", () => {
  assert.match(friendConversation, /<textarea id="friend-chat-body" value=\{body\} maxLength=\{8000\}/);
  assert.match(friendConversation, /if \(Array\.from\(value\)\.length > 4000\) \{[\s\S]*?return;/);
  assert.match(friendConversation, /onChange=\{\(event\) => \{\s*const value = event\.target\.value;[\s\S]*?setBody\(value\);[\s\S]*?sessionStorage\.setItem\(draftKey, value\)/);
  assert.match(friendConversation, /setMessagePreview\(\{\s*messageId: savedAttempt\?\.messageId \?\? null,\s*body: messageBody,\s*status: "sending"/);
  assert.match(friendConversation, /<form aria-busy=\{busy \|\| loadState === "loading"\}[\s\S]*?onSubmit=\{\(event\) => \{ event\.preventDefault\(\); void send\(pending\); \}\}/);
  assert.match(friendConversation, /Your message,|You · \{messagePreview\.status/);
});

test("friend chat can send during history recovery without losing the visible draft", () => {
  const send = friendConversation.match(/async function send\(retry: boolean\) \{([\s\S]*?)\n  \}/)?.[1];
  assert.ok(send, "send handler exists");
  assert.match(send, /if \(!ownerRead \|\| !canUpdateConversation\(ownerRead\) \|\| !authMatchesOwner \|\| busy\s*\|\| sendLockRef\.current\?\.conversationKey === conversationKey\) return;/);
  assert.doesNotMatch(send, /loadState !== "ready"/);
  assert.match(friendConversation, /const sendLockRef = useRef<\{ conversationKey: string; token: symbol \} \| null>\(null\)/);
  assert.match(send, /sendLockRef\.current = \{ conversationKey, token: sendToken \};\s*setBusy\(true\)/);
  assert.match(send, /finally \{\s*if \(sendLockRef\.current\?\.token === sendToken\) sendLockRef\.current = null;\s*if \(canUpdateConversation\(ownerRead\)\) setBusy\(false\);/);
  assert.match(
    friendConversation,
    /<button type="submit" disabled=\{busy \|\| \(!pending && !body\.trim\(\)\)\}>/,
  );
  assert.match(friendConversation, /setBody\(value\);[\s\S]*?sessionStorage\.setItem\(draftKey, value\)/);
  assert.match(friendConversation, /if \(event\.key !== "Enter" \|\| event\.shiftKey/);
  assert.match(friendConversation, /loadState !== "ready" && messagePreview && <ol/);
  assert.match(friendConversation, /event\.preventDefault\(\);\s*void send\(pending\);/);
});

test("Circle creation preview does not announce every keystroke and action feedback uses distinct tones", () => {
  assert.doesNotMatch(circles, /className="circle-create-preview" aria-live=/);
  assert.match(
    readFileSync(new URL("../src/components/community/community.module.css", import.meta.url), "utf8"),
    /\.community-alert\[role="status"\][^\n]*--community-success/,
  );
});
