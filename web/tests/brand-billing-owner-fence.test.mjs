import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { AuthenticatedOwnerFence } from "../src/lib/authenticated-owner-fence.ts";

const owner = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const other = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const component = readFileSync(new URL("../src/components/brand/brand-billing.tsx", import.meta.url), "utf8");
const route = readFileSync(new URL("../src/app/app/brand/billing/page.tsx", import.meta.url), "utf8");

test("Brand Billing payment reads are unavailable until the route owner is confirmed", () => {
  const fence = new AuthenticatedOwnerFence();
  assert.equal(fence.begin(owner), null);
  fence.setOwner(owner);
  const read = fence.begin(owner);
  assert.ok(read);
  assert.equal(fence.isCurrent(read, owner), true);
  assert.equal(fence.begin(other), null);
  assert.match(component, /const current = ownerMatches && loaded\.workspaceId === workspaceId \? loaded : null/);
  assert.match(component, /visibleState === "checking_owner"/);
  assert.match(component, /visibleState === "owner_mismatch"/);
});

test("Brand Billing clears private rows and invalidates pending reads on sign-out or account switch", () => {
  const fence = new AuthenticatedOwnerFence();
  fence.setOwner(owner);
  const read = fence.begin(owner);
  assert.ok(read);
  fence.setOwner(other);
  assert.equal(fence.isCurrent(read, owner), false);
  fence.setOwner(null);
  assert.equal(fence.begin(owner), null);
  assert.match(component, /client\.auth\.onAuthStateChange\([\s\S]*?session\?\.user\.id/);
  assert.match(component, /client\.auth\.getUser\(\)/);
  assert.match(component, /requestGeneration\.current \+= 1;[\s\S]*?loadedRef\.current = empty;[\s\S]*?setLoaded\(empty\)/);
  assert.match(component, /ownerFence\.current\.isCurrent\(ownerRead, ownerId\)/);
});

test("Brand Billing list and preflight requests use the verified route owner's token", () => {
  assert.match(route, /const authenticatedUser = auth\.user/);
  assert.match(route, /<BrandBillingPage workspaceId=\{resume\.workspaceId\} ownerId=\{authenticatedUser\.id\}/);
  assert.match(component, /captureOwnerAccessToken\(client, ownerId\)/);
  assert.match(component, /const ownerClient = createOwnerAccessClient\(accessToken\)/);
  assert.match(component, /listBrandBillingDeals\(ownerClient, workspaceId/);
  assert.match(component, /getDealPaymentPreflight\(ownerClient, deal\.deal_id\)/);
  assert.match(component, /getDealPaymentPreflight\(createOwnerAccessClient\(accessToken\), dealId\)/);
});

test("mounted Billing rechecks the loaded deal pages when it can refresh safely", () => {
  assert.match(component, /if \(!ownerMatches \|\| loading \|\| retryingDealId !== null\) return;/);
  assert.match(component, /document\.visibilityState !== "visible" \|\| navigator\.onLine === false/);
  assert.match(component, /startVisibleOnlineRefreshPoll\(recheck\)/);
  for (const event of ["focus", "pageshow", "online", "visibilitychange"]) {
    assert.ok(component.includes(`addEventListener("${event}", recheck)`));
    assert.ok(component.includes(`removeEventListener("${event}", recheck)`));
  }
  assert.match(component, /fetchPage\(null, false\)\.finally/);
  assert.match(component, /refreshBrandBillingPages\(pageCount,\s*previous\?\.rows\.map\(\(row\) => row\.deal\.deal_id\) \?\? \[\], read, isCurrent\)/);
  assert.match(component, /isBrandInboxAccessError\(error\)\) \{\s*const empty = emptyBillingPage\(workspaceId\);[\s\S]*?setState\("access_denied"\)/);
});
