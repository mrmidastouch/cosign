import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { creatorBoardStatusOwnerMatches } from "../src/lib/creator-board-application-status-reads.ts";

const component = await readFile(new URL(
  "../src/components/board/creator-board.tsx", import.meta.url,
), "utf8");
const route = await readFile(new URL("../src/app/board/page.tsx", import.meta.url), "utf8");
const publicRoute = await readFile(new URL("../src/app/campaigns/page.tsx", import.meta.url), "utf8");

test("private Creator Board statuses require a matching browser and server owner", () => {
  const owner = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
  assert.equal(creatorBoardStatusOwnerMatches(owner, owner.toUpperCase()), true);
  assert.equal(creatorBoardStatusOwnerMatches(owner, "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"), false);
  assert.equal(creatorBoardStatusOwnerMatches(owner, null), false);
  assert.equal(creatorBoardStatusOwnerMatches(null, owner), false);
});

test("authenticated Board status reads use a token-pinned client for the route owner", () => {
  assert.match(route, /<ConnectedCreatorBoard ownerUserId=\{data\.user\.id\}/);
  assert.match(component, /creatorBoardStatusOwnerMatches\(ownerUserId, creatorUserId\)/);
  assert.match(component, /statuses: \(cards, expectedOwnerId\) => runWithOwnerAccess\([\s\S]*?creatorClient, expectedOwnerId,[\s\S]*?getCreatorApplicationStatuses\(ownerClient, cards\)/);
  assert.match(component, /if \(browseOnly \|\| publicBrowse \|\| !ownerMatches \|\| !creatorUserId\) return/);
  assert.match(component, /if \(browseOnly \|\| publicBrowse \|\| !ownerMatches \|\| !ownerUserId \|\| snapshot\.length === 0\) return/);
  assert.equal((component.match(/if \(canReadStatuses && statusRequest !== null\) \{\s*void withBoardReadTimeout\(services\.statuses\(page\.cards, ownerUserId\)\)/g) ?? []).length, 2,
    "both first-page and paginated status reads must wait for the route owner check");
});

test("public campaign browsing remains anonymous and skips private application status reads", () => {
  assert.match(publicRoute, /<ConnectedCreatorBoard appearance="dark" browseOnly publicBrowse \/>/);
  assert.match(component, /const canReadStatuses = !browseOnly && !publicBrowse && ownerMatches && typeof ownerUserId === "string"/);
});
