import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const component = readFileSync(new URL(
  "../src/components/community/creator-community.tsx", import.meta.url,
), "utf8");
const route = readFileSync(new URL(
  "../src/app/app/creator/community/friends/[profileId]/page.tsx", import.meta.url,
), "utf8");

test("friend profile content stays hidden until browser auth matches its server route owner", () => {
  assert.match(route, /const user = auth\.user/);
  assert.match(route, /<CreatorFriendProfileOwnerGate userId=\{user\.id\}>[\s\S]*?<article className="community-profile-card">[\s\S]*?<\/CreatorFriendProfileOwnerGate>/);
  assert.match(component, /client\.auth\.onAuthStateChange\(\(_event, session\) =>/);
  assert.match(component, /session\?\.user\.id\.toLowerCase\(\) === expectedOwner/);
  assert.match(component, /if \(!sessionChecked \|\| sessionOwner\?\.toLowerCase\(\) !== userId\.toLowerCase\(\)\)/);
  assert.match(component, /if \(session\?\.user\) \{\s*router\.replace\("\/"\)/);
  assert.match(component, /router\.replace\(`\/auth\?mode=signin&next=\$\{encodeURIComponent\(next\)\}`\)/);
});

test("friend profile actions dispatch and retry with the captured route-owner token", () => {
  assert.match(route, /<CreatorFriendProfileActions profile=\{profile\} sharing=\{analyticsSharing\} userId=\{user\.id\}/);
  const actions = component.slice(component.indexOf("export function CreatorFriendProfileActions"));
  assert.match(actions, /const ownerRead = ownerFence\.current\.begin\(\)/);
  assert.match(actions, /captureOwnerAccessToken\(client, userId\)/);
  assert.match(actions, /new CreatorFriendActionSession\(createOwnerAccessClient\(accessToken\)\)/);
  assert.match(actions, /sessionRef\.current = null;\s*setBusy\(false\);\s*setRetryPending\(false\);\s*setPendingCommand\(null\)/);
  const authListener = actions.split("async function act")[0];
  assert.doesNotMatch(authListener, /router\.replace\(/, "the enclosing owner gate is the sole session-change navigator");
  const retry = actions.match(/async function retry\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(retry, /ownerFence\.current\.begin\(\)/);
  assert.match(retry, /session\.retryPending\(\)/);
  assert.match(retry, /ownerFence\.current\.isCurrent\(ownerRead\)/);
});
