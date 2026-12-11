import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { CreatorWalletOwnerFence } from "../src/lib/creator-wallet-owner-fence.ts";

const owner = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA";
const other = "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB";
const component = readFileSync(new URL("../src/components/desks/creator-wallet.tsx", import.meta.url), "utf8");
const route = readFileSync(new URL("../src/app/app/creator/office/wallet/page.tsx", import.meta.url), "utf8");

test("Creator Wallet reads require the routed authenticated owner", () => {
  const fence = new CreatorWalletOwnerFence();
  assert.equal(fence.begin(owner), null);
  fence.setOwner(owner.toLowerCase());
  const read = fence.begin(owner);
  assert.deepEqual(read, { ownerId: owner.toLowerCase(), generation: 1 });
  assert.equal(fence.isCurrent(read, owner), true);
  assert.equal(fence.begin(other), null);
});

test("sign-out and account switches invalidate in-flight Wallet reads", () => {
  const fence = new CreatorWalletOwnerFence();
  fence.setOwner(owner);
  const read = fence.begin(owner);
  assert.ok(read);
  assert.equal(fence.setOwner(other), true);
  assert.equal(fence.isCurrent(read, owner), false);
  assert.equal(fence.begin(owner), null);
  assert.equal(fence.setOwner(null), true);
  assert.equal(fence.begin(other), null);
});

test("same-owner token refresh does not invalidate current Wallet work", () => {
  const fence = new CreatorWalletOwnerFence();
  fence.setOwner(owner);
  const read = fence.begin(owner);
  assert.equal(fence.setOwner(owner.toLowerCase()), false);
  assert.equal(fence.isCurrent(read, owner), true);
});

test("the Wallet route passes its server-authenticated owner to the live screen", () => {
  assert.match(route, /<CreatorWallet ownerId=\{authenticatedUser\.id\}/);
  assert.match(component, /client\.auth\.onAuthStateChange/);
  assert.match(component, /client\.auth\.getUser\(\)/);
  assert.match(component, /authEventVersion === versionAtRead/);
  assert.match(component, /ownerFence\.current\?\.begin\(ownerId\)/);
  assert.match(component, /ownerFence\.current\?\.isCurrent\(read, ownerId\)/);
  assert.match(component, /setLoaded\(null\)/);
  assert.match(component, /const records = ownerMatches \? loaded\?\.records \?\? \[\] : \[\]/);
  assert.match(component, /Sign in to view your payment records\./);
  assert.match(component, /different signed-in Creator account/);
});
