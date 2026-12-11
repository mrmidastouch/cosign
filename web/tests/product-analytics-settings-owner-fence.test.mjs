import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { AuthenticatedOwnerFence } from "../src/lib/authenticated-owner-fence.ts";

const ownerA = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const ownerB = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("analytics preference reads become current only for the verified route owner", () => {
  const fence = new AuthenticatedOwnerFence();
  assert.equal(fence.begin(ownerA), null);
  fence.setOwner(ownerA.toUpperCase());
  const first = fence.begin(ownerA);
  assert.ok(first);
  assert.equal(fence.isCurrent(first, ownerA), true);

  fence.setOwner(ownerB);
  assert.equal(fence.isCurrent(first, ownerA), false);
  assert.equal(fence.begin(ownerA), null);
  fence.setOwner(ownerA);
  const resumed = fence.begin(ownerA);
  assert.ok(resumed);
  assert.equal(fence.isCurrent(first, ownerA), false);
  assert.equal(fence.isCurrent(resumed, ownerA), true);
});

test("analytics consent stays hidden until INITIAL_SESSION matches, then all RPCs use owner access", () => {
  const settings = read("../src/components/settings/product-analytics-settings.tsx");
  const page = read("../src/app/settings/analytics/page.tsx");
  assert.match(settings, /load: \(\) => runWithOwnerAccess\(client, userId, \(ownerClient\) =>/);
  assert.match(settings, /save: \(attempt\) => runWithOwnerAccess\(client, userId, \(ownerClient\) =>/);
  assert.match(settings, /if \(event === "INITIAL_SESSION"\) authInitializedRef\.current = true/);
  assert.match(settings, /if \(!matchesOwner\) \{[\s\S]*?redirectToSignIn\(\);[\s\S]*?return;/);
  assert.match(settings, /if \(phase === "checking"\) \{[\s\S]*?Checking your sign-in/);
  assert.match(settings, /setAttempt\(null\);[\s\S]*?setPhase\("checking"\)/);
  assert.match(settings, /disabled=\{saving \|\| !changed\}/);
  assert.match(settings, /attempt \? "Retry same change"/);
  assert.match(page, /<ProductAnalyticsSettings userId=\{user\.id\} role=\{identities\.role\}\/>/);
  assert.doesNotMatch(page, /loadMyProductAnalyticsPreference/);
});
