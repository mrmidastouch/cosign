import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { readCircleMessageHistory } from "../src/lib/circle-message-history.ts";
import { CreatorCircleOwnerFence } from "../src/lib/creator-circle-owner-fence.ts";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const component = read("../src/components/community/creator-circles.tsx");

test("Circle refresh replaces cached history with current authorized pages through the loaded time range", async () => {
  const cursor = { sentAt: "2026-10-02T09:02:00.000100Z", messageId: "latest" };
  const olderCursor = { sentAt: "2026-10-02T09:01:00Z", messageId: "older" };
  const latest = { message_id: "latest", body: "latest" };
  const older = { message_id: "older", body: "[Message removed]" };
  const pages = [];
  const readPage = async (before) => {
    pages.push(before);
    return before
      ? { messages: [older], nextCursor: olderCursor }
      : { messages: [latest], nextCursor: cursor };
  };
  assert.deepEqual(await readCircleMessageHistory(readPage, null, () => true), {
    messages: [latest], nextCursor: cursor,
  });
  assert.deepEqual(pages.splice(0), [undefined]);
  assert.deepEqual(await readCircleMessageHistory(readPage, Date.parse(cursor.sentAt), () => true), {
    messages: [latest, older], nextCursor: olderCursor,
  });
  assert.deepEqual(pages.splice(0), [undefined, cursor]);
  assert.equal(await readCircleMessageHistory(readPage, Date.parse(cursor.sentAt), () => false), null);
  assert.deepEqual(pages, [undefined]);
  assert.match(component, /setMessages\(\[\.\.\.page\.messages\]\.reverse\(\)\)/);
});

test("Circle refresh stops and reports a stalled history cursor", async () => {
  const cursor = { sentAt: "2026-10-02T09:02:00.000100Z", messageId: "same" };
  let reads = 0;
  await assert.rejects(readCircleMessageHistory(async () => {
    reads += 1;
    return { messages: [{ message_id: "same" }], nextCursor: cursor };
  }, Date.parse(cursor.sentAt), () => true), /cursor did not advance/);
  assert.equal(reads, 2);
});

test("Circle chat subscribes privately and refreshes only through authorized history reads", () => {
  assert.match(component, /const topic = `circle:\$\{circleId\.toLowerCase\(\)\}:channel:\$\{channelId\.toLowerCase\(\)\}:messages`;/);
  assert.match(component, /client\.channel\(topic, \{ config: \{ private: true \} \}\)/);
  assert.match(component, /realtime\.on\("broadcast", \{ event: "circle_messages_changed" \}, scheduleRefresh\)/);
  assert.match(component, /refreshLatestMessages\(circleId, channelId, generation\)/);
  assert.match(component, /listCreatorCircleMessages\(client, circleId, channelId, before\)/);
  assert.match(component, /setInterval\([\s\S]*?\}, 60000\)/);
  assert.match(component, /document\.addEventListener\("visibilitychange"/);
  assert.match(component, /window\.addEventListener\("online"/);
  assert.match(component, /messageReadSequence\.current !== request/);
});

test("an authorization denial closes the Circle and fences off in-flight room and history reads", () => {
  const revoke = component.match(/const revokeCircleAccess = useCallback\(\(circleId: string\) => \{([\s\S]*?)\n  \}, \[\]\)/)?.[1] ?? "";
  assert.match(revoke, /roomAccessGeneration\.current \+= 1;\s*messageGeneration\.current \+= 1;/);
  assert.match(revoke, /setRoomState\("unavailable"\);\s*setRoom\(null\);/);
  assert.match(revoke, /setMessages\(\[\]\); setMessageCursor\(null\)/);
  assert.match(revoke, /setMessageDraft\(""\); setPendingMessage\(null\)/);
  assert.match(component, /if \(roomUnavailable\) return;/);
  assert.match(component, /roomAccessGeneration\.current !== roomAccess/);
  assert.match(component, /if \(isCircleReadDenied\(cause\)\) revokeCircleAccess\(circleId\);\s*else if \(messageReadSequence\.current === request\) setMessageRefreshError\(true\)/);
  const unavailable = component.split('if (roomUnavailable) return <section')[1]?.split('if (roomState === "error")')[0];
  assert.match(unavailable, /This Circle is no longer available/);
  assert.doesNotMatch(unavailable, /room\.name|circle-composer|circle-messages/);
});

test("Circle message sends show a scoped sending/sent/unconfirmed bubble and reconcile by server ID", () => {
  const send = component.match(/async function sendMessage\(event: FormEvent<HTMLFormElement>\) \{([\s\S]*?)\n  \}/)?.[1];
  assert.ok(send, "Circle message submit handler exists");
  assert.match(send, /setPendingMessage\(\{ circleId, channelId, body, messageId: null, status: "sending" \}\)/);
  assert.match(send, /updateEcho\(result\.messageId \?\? null, "sent"\)/);
  assert.match(send, /actions\.hasPendingResult\) updateEcho\(null, "unconfirmed"\)/);
  assert.match(component, /page\.messages\.some\(\(message\) => message\.message_id === echo\.messageId\)/);
  assert.match(component, /visiblePendingMessage\.status === "sending" \? "Sending…"/);
  assert.match(component, /"Not confirmed · retry available"/);
});

test("Circle private data and pending actions are fenced across Creator account changes", () => {
  assert.match(component, /client\.auth\.onAuthStateChange/);
  assert.match(component, /setAccess\(null\); setCircles\(\[\]\); setInvites\(\[\]\)/);
  assert.match(component, /setMessages\(\[\]\); setMessageCursor\(null\); setMessageState\("loading"\)/);
  assert.match(component, /new CreatorCircleActionSession\(client\), \[client, authOwnerId\]/);
  assert.match(component, /ownerFence\.current\.isCurrent\(ownerRead\)/);
  assert.match(component, /loadedOwnerId !== authOwnerId/);
  assert.match(component, /Sign in to view your Circles/);
});

test("Circle owner changes invalidate pending reads while token refresh preserves them", () => {
  const first = "11111111-1111-4111-8111-111111111111";
  const second = "22222222-2222-4222-8222-222222222222";
  const fence = new CreatorCircleOwnerFence();
  assert.equal(fence.begin(), null);
  assert.equal(fence.setOwner(first), true);
  const pending = fence.begin();
  assert.ok(pending);
  assert.equal(fence.isCurrent(pending), true);
  assert.equal(fence.setOwner(first.toUpperCase()), false);
  assert.equal(fence.isCurrent(pending), true);
  assert.equal(fence.setOwner(second), true);
  assert.equal(fence.isCurrent(pending), false);
  const secondRead = fence.begin();
  assert.ok(secondRead);
  assert.equal(fence.setOwner(null), true);
  assert.equal(fence.begin(), null);
  assert.equal(fence.isCurrent(secondRead), false);
});
