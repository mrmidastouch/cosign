import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const community = readFileSync(new URL("../src/components/community/creator-community.tsx", import.meta.url), "utf8");
const circles = readFileSync(new URL("../src/components/community/creator-circles.tsx", import.meta.url), "utf8");
const styles = readFileSync(new URL("../src/components/community/community.module.css", import.meta.url), "utf8");

test("Creator search ignores results made stale by a username change", () => {
  assert.match(community, /const searchGeneration = useRef\(0\)/);
  assert.match(community, /searchGeneration\.current \+= 1/);
  assert.match(community, /if \(searchGeneration\.current !== current \|\| !ownerFence\.current\.isCurrent\(ownerRead\)\) return/,
    "search results are rejected after either a newer query or a Creator account switch");
});

test("friend and Circle pagination show a specific error beside an accessible retry", () => {
  assert.match(community, /The next page of connections couldn’t load\./);
  assert.match(community, /aria-describedby=\{state === "more_error" \? "community-more-error"/);
  assert.match(circles, /Older messages couldn’t load\./);
  assert.match(circles, /aria-describedby=\{olderMessagesError \? "circle-older-messages-error"/);
  assert.match(styles, /\.community-more-error[^\n]*--community-error-ink/);
});

test("Circle empty states reflect posting permissions and server-confirmed join eligibility", () => {
  assert.match(circles, /No messages yet\.[\s\S]*?canPost[\s\S]*?Posting isn’t available to you in this channel\./);
  assert.match(circles, /access\.join_unlocked \? "Joining unavailable" : "Join at 25% of rank milestones"/);
  assert.match(circles, /"Join access unavailable"/);
});

test("success notices do not add a redundant refresh action or a sample Circle preview", () => {
  assert.match(community, /actionMessageIsError && <button[^]*?Refresh list/s);
  assert.match(circles, /noticeIsError && <button[^]*?>Refresh<\/button>/s);
  assert.doesNotMatch(circles, /circle-create-preview|Your circle name|Your Circle purpose will appear here/);
});
