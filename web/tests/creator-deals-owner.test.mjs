import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  creatorDealsSessionMatchesOwner,
  normalizeCreatorDealsOwnerId,
} from "../src/lib/creator-deals-owner.ts";

const component = readFileSync(new URL(
  "../src/components/deals/creator-deals.tsx", import.meta.url,
), "utf8");

test("Creator Deals owner comparison handles missing ids and UUID casing", () => {
  const owner = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA";
  assert.equal(normalizeCreatorDealsOwnerId(owner), owner.toLowerCase());
  assert.equal(normalizeCreatorDealsOwnerId("  "), null);
  assert.equal(creatorDealsSessionMatchesOwner(owner, owner.toLowerCase()), true);
  assert.equal(creatorDealsSessionMatchesOwner(null, owner), false);
  assert.equal(creatorDealsSessionMatchesOwner("bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", owner), false);
});

test("Creator Deals clears account-scoped data and fences reads on auth changes", () => {
  assert.match(component, /client\.auth\.onAuthStateChange\([\s\S]*?generation\.current \+= 1;[\s\S]*?setDeals\(\[\]\);[\s\S]*?setPaymentStatuses\(\{\}\);[\s\S]*?setCursor\(null\);/);
  assert.match(component, /setResponseAttempts\(storageKey \? readResponseAttempts\(storageKey\) : \{\}\);/);
  assert.match(component, /if \(authMatchesOwner !== true\) \{\s*setState\(authMatchesOwner === null \? "loading" : "error"\);\s*return;\s*\}/);
  assert.match(component, /const isCurrent = \(\) => active && current === generation\.current;/);
  assert.match(component, /if \(!page \|\| !isCurrent\(\)\) return;\s*loadedBoundary\.current = oldestDealCursor\(page\.items\);\s*setDeals\(page\.items\.map/);
  assert.match(component, /This Creator workspace belongs to a different signed-in account\./);
  assert.match(component, /href="\/auth\?mode=signin">Sign in/);
});

test("Creator Deals refreshes loaded pages and retains appended deals during avatar reads", () => {
  assert.match(component, /refreshDealPages\(loadedBoundary\.current, read, isCurrent\)/);
  assert.match(component, /await listCreatorDealPage\(client, \{ before: cursor \}\);\s*if \(current !== generation\.current\) return;\s*loadedBoundary\.current = oldestDealCursor\(page\.deals\) \?\? loadedBoundary\.current;/);
  assert.match(component, /setDeals\(\(previous\) => previous\.map\(\(deal\) => avatars\.has\(deal\.deal_id\.toLowerCase\(\)\)/);
});

test("Creator outreach responses use the verified owner and ignore results after a session change", () => {
  const respond = component.match(/async function sendOutreachResponse[\s\S]*?(?=async function loadMore)/)?.[0] ?? "";
  assert.match(respond, /const requestOwner = authGeneration\.current;/);
  assert.match(respond, /await runWithOwnerAccess\(client, normalizedUserId, \(ownerClient\) =>\s*respondToCreatorOutreachOffer\(ownerClient, attempt\)\);\s*if \(requestOwner !== authGeneration\.current\) return;/);
  assert.match(respond, /catch \{\s*if \(requestOwner !== authGeneration\.current\) return;/);
  assert.match(respond, /finally \{\s*if \(requestOwner === authGeneration\.current\) \{/);
});
