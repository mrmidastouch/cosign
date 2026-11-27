import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const route = read("../src/app/staff/support/page.tsx");
const queue = read("../src/components/staff/support-queue.tsx");
const conversation = read("../src/components/support/support-conversation.tsx");

test("staff Support loads only for the server-authenticated user and remounts by owner", () => {
  assert.match(route, /client\.auth\.getUser\(\)/);
  assert.match(route, /const userId = data\.user\?\.id/);
  assert.match(route, /SupportQueue key=\{userId\.toLowerCase\(\)\}/);
  assert.match(route, /userId=\{userId\}/);
});

test("staff case lists wait for the verified staff session and use its captured token", () => {
  assert.match(queue, /const authMatchesRef = useRef\(false\)/);
  assert.match(queue, /runWithOwnerAccess\(client, userId,[\s\S]*?listSupportTickets\(ownerClient, nextFilter, before\)/);
  assert.match(queue, /const pageCount = filter === nextFilter \? loadedPages\.current : 1/);
  assert.match(queue, /refreshLoadedPages\(pageCount, read, \(item\) => item\.ticket_id, isCurrent\)/);
  assert.match(queue, /observeStaffSession\(client, userId, \(access\) => \{[\s\S]*?if \(access !== "ready"\)[\s\S]*?invalidateOwner\(\)/);
  assert.match(queue, /if \(needsReload\) void latestLoad\.current\("open"\)/);
  assert.match(queue, /if \(!ownerReady\)[\s\S]*?Checking your staff sign-in…/);
  assert.match(queue, /const invalidateOwner = useCallback\(\(\) => \{[\s\S]*?setTickets\(\[\]\)[\s\S]*?setSelectedID\(null\)/);
  assert.match(queue, /ownerGeneration\.current !== requestOwnerGeneration/);
});

test("staff conversations pin history, replies, and status changes to the same route owner", () => {
  assert.match(conversation, /userId: string/);
  assert.match(conversation, /const withOwner = <T,>\(request:[\s\S]*?runWithOwnerAccess\(client, userId, request\)/);
  for (const name of [
    "listSupportTicketMessages", "getMySupportTicket",
    "replyToSupportTicket", "transitionSupportTicket",
  ]) {
    assert.match(conversation, new RegExp(`withOwner\\([\\s\\S]*?${name}\\(ownerClient`), `${name} must use the route owner token`);
  }
  assert.doesNotMatch(conversation, /listSupportTickets/);
  assert.match(conversation,
    /if \(!staff \|\| observedVersion\.current === ticket\.version\) return;\s*observedVersion\.current = ticket\.version;\s*void loadMessages\(\)/);
});
