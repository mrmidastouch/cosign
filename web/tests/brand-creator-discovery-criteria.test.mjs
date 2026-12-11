import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const component = await readFile(new URL(
  "../src/components/brand/brand-creator-discovery.tsx", import.meta.url,
), "utf8");

test("search, format, retry, and workspace changes hide stale Creator results immediately", () => {
  assert.match(component, /JSON\.stringify\(\[userId, workspaceId, search, kind, retry\]\)/);
  assert.match(component, /const resultsAreCurrent = resultCriteriaKey === currentCriteriaKey;\s*const resultState = !ownerSessionReady \? "loading" : !ownerMatches \? "owner_mismatch"\s*: resultsAreCurrent \? state : "loading"/);
  assert.match(component, /function invalidateDiscoveryResults\(\) \{\s*generation\.current \+= 1;\s*setCreators\(\[\]\);\s*setPortraits\(\{\}\);\s*setCursor\(null\);\s*setResultCriteriaKey\(null\);\s*setState\("loading"\);/);
  assert.match(component, /function submitSearch\([\s\S]*?invalidateDiscoveryResults\(\)/);
  assert.match(component, /if \(kind === category\.key\) return;\s*invalidateDiscoveryResults\(\);\s*setKind\(category\.key\)/);
  assert.match(component, /previousWorkspaceId\.current === workspaceId[\s\S]*?setCreators\(\[\]\)[\s\S]*?setCursor\(null\)[\s\S]*?setFitCampaign\(null\)[\s\S]*?setOutreachCreator\(null\)/);
  assert.match(component, /aria-busy=\{resultState === "loading" \|\| resultState === "more"\}/);
});

test("discovery keeps server-backed paging and rejects late results from old criteria", () => {
  assert.match(component, /runWithOwnerAccess\(client, userId, \(owner\) =>\s*listDiscoverableCreators\(owner, workspaceId, \{\s*before, search, campaignType: kind/);
  assert.match(component, /services\.list\(null, search, kind\)/);
  assert.match(component, /services\.list\(cursor, search, kind\)/);
  assert.match(component, /current !== generation\.current/);
  assert.match(component, /setCreators\(page\.creators\)/);
});

test("fit campaign details remain published and scoped to the active workspace", () => {
  assert.match(component, /loadCampaignSnapshot\(client, campaignId, "published"\)/);
  assert.match(component, /snapshot\.campaign\.visibility !== "public"/);
  assert.match(component, /snapshot\.campaign\.state !== "published"/);
  assert.match(component, /snapshot\.campaign\.published_version !== snapshot\.version\.version/);
  assert.match(component, /fitCampaignWorkspaceId === workspaceId/);
  assert.match(component, /fitCampaignsWorkspaceId === workspaceId/);
});
