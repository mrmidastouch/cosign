import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { BrandCreatorDiscoveryOwnerFence } from "../src/lib/brand-creator-discovery-owner-fence.ts";

const component = await readFile(new URL(
  "../src/components/brand/brand-creator-discovery.tsx", import.meta.url,
), "utf8");
const route = await readFile(new URL(
  "../src/app/brand/creators/page.tsx", import.meta.url,
), "utf8");

test("Brand discovery owner fence rejects stale reads after sign-out or account switch", () => {
  const fence = new BrandCreatorDiscoveryOwnerFence();
  assert.equal(fence.begin("brand-a"), null);
  fence.setOwner(" BRAND-A ");
  const read = fence.begin("brand-a");
  assert.ok(read);
  assert.equal(fence.isCurrent(read, "brand-a"), true);
  assert.equal(fence.begin("brand-b"), null);

  fence.setOwner("brand-b");
  assert.equal(fence.isCurrent(read, "brand-a"), false);
  const nextRead = fence.begin("brand-b");
  assert.ok(nextRead);
  fence.setOwner(null);
  assert.equal(fence.isCurrent(nextRead, "brand-b"), false);
  assert.equal(fence.begin("brand-b"), null);
});

test("Brand discovery receives the route owner, subscribes before bootstrap, and clears private state on owner changes", () => {
  assert.match(route, /<ConnectedBrandCreatorDiscovery[\s\S]*?userId=\{data\.user\.id\}/);
  assert.match(component, /client\.auth\.onAuthStateChange\([\s\S]*?listener\(session\?\.user\.id \?\? null\)/);
  assert.match(component, /const unsubscribe = services\.subscribeOwner[\s\S]*?void services\.getOwner\(\)/);
  assert.match(component, /if \(ownerFence\.current\.setOwner\(normalized\)\)\s*\{[\s\S]*?setCreators\(\[\]\)[\s\S]*?setFitCampaigns\(\[\]\)[\s\S]*?setOutreachCreator\(null\)/);
  assert.match(component, /const ownerMatches = ownerSessionReady[\s\S]*?sessionOwnerId\?\.toLowerCase\(\) === userId\.toLowerCase\(\)/);
  assert.match(component, /if \(!ownerMatches \|\| !cursor \|\| state === "more"\) return/);
  assert.match(component, /listOutreachCampaigns: \(\) => runWithOwnerAccess\(client, userId,[\s\S]*?listBrandOutreachCampaigns\(ownerClient, workspaceId, userId\)/);
  assert.match(component, /sendOffer: \(attempt, legacy\) => runWithOwnerAccess\(client, userId,[\s\S]*?sendCampaignOutreachOffer\(ownerClient, \{ \.\.\.attempt, expectedActorId: userId \}\)/);
  assert.match(component, /cosign:campaign-outreach:\$\{userId\}:\$\{workspaceId\}/);
  assert.match(component, /currentOutreachCreator && outreachReady/);
});
