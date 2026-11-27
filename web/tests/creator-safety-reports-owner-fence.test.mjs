import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const route = read("../src/app/staff/reports/page.tsx");
const queue = read("../src/components/staff/creator-safety-reports-queue.tsx");

test("staff reports pass the server-authenticated owner into the private client queue", () => {
  assert.match(route, /client\.auth\.getUser\(\)/);
  assert.match(route, /if \(error \|\| !data\.user\) return redirectToSignIn\(\)/);
  assert.match(route, /CreatorSafetyReportsQueue key=\{data\.user\.id\.toLowerCase\(\)\} ownerId=\{data\.user\.id\}/);
});

test("private report reads and triage dispatch through the verified owner token", () => {
  assert.match(queue, /runWithOwnerAccess\(client, ownerId, \(ownerClient\) =>\s*listCreatorSafetyReportsWithContent\(ownerClient, nextFilter, nextCursor\)\)/);
  assert.match(queue, /runWithOwnerAccess\(client, ownerId, \(ownerClient\) =>\s*transitionCreatorSafetyReport\(ownerClient, attempt\)\)/);
  assert.match(queue, /ownerGeneration\.current/);
  assert.match(queue, /requestGeneration !== ownerGeneration\.current \|\| !ownerMatchesRef\.current/);
});

test("the queue hides initial server rows until MFA is verified and clears them on session change", () => {
  assert.match(queue, /observeStaffSession\(client, ownerId, \(access\) => \{[\s\S]*?if \(access !== "ready"\)[\s\S]*?invalidateOwner\(\)/);
  assert.match(queue, /if \(!ownerReady\)[\s\S]*?Checking your staff sign-in…/);
  const invalidation = queue.slice(queue.indexOf("const invalidateOwner"), queue.indexOf("\n  const load"));
  assert.match(invalidation, /setReports\(\[\]\)/);
  assert.match(invalidation, /pendingRef\.current = null/);
  assert.match(invalidation, /ownerGeneration\.current \+= 1/);
});
