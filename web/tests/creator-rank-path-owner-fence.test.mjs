import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("rank path passes its server-authenticated Creator owner to the client gate", () => {
  const route = read("../src/app/app/creator/office/rank-path/page.tsx");
  const component = read("../src/components/desks/creator-rank-path.tsx");

  assert.match(route, /const user = auth\.user/);
  assert.match(route, /if \(authError \|\| !user\) return redirectToSignIn\(\)/);
  assert.match(route, /<CreatorRankPath userId={user\.id} snapshot={snapshot}/);
  assert.match(component, /const \[sessionChecked, setSessionChecked\] = useState\(false\)/);
  assert.match(component,
    /if \(!sessionChecked \|\| sessionOwner\?\.toLowerCase\(\) !== userId\.toLowerCase\(\)\) \{/);
  assert.match(component, /client\.auth\.onAuthStateChange\(/);
  assert.match(component, /setSessionOwner\(null\)/);
  assert.match(component, /router\.replace\(`\/auth\?mode=signin&next=/);
  assert.match(component, /<CreatorProgressionProvider mode="rank-path" userId={userId}/);
});

test("progression revalidation reads only through the authenticated route owner", () => {
  const provider = read("../src/components/desks/creator-progression-provider.tsx");

  assert.match(provider,
    /runWithOwnerAccess\(client, userId,[\s\S]*?loadMyCreatorProgression\(ownerClient\)\)/);
  assert.match(provider,
    /runWithOwnerAccess\(client, userId,[\s\S]*?loadMyCreatorRankPath\(ownerClient\)\)/);
  assert.doesNotMatch(provider, /loadMyCreatorProgression\(client\)|loadMyCreatorRankPath\(client\)/);
});
