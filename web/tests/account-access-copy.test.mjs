import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";

const page = readFileSync(new URL("../src/app/app/page.tsx", import.meta.url), "utf8");

test("signed-in website status does not promise iOS access before native auth is connected", () => {
  assert.match(page, /iOS sign-in isn’t connected in this preview yet/);
  assert.match(page, /When iOS account access is enabled/);
  assert.doesNotMatch(page, /Your account is shared between the website and the iOS app/);
  assert.doesNotMatch(page, /sign in on the website and iOS app with the same account/);
});
