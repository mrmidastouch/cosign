import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";

const page = readFileSync(new URL("../src/app/app/page.tsx", import.meta.url), "utf8");

test("signed-in account status explains when workspace setup is still gated", () => {
  assert.match(page, /Your workspace isn’t available yet/);
  assert.match(page, /Onboarding can’t resume yet/);
  assert.match(page, /Account setup isn’t available yet/);
  assert.match(page, /if \(onboardingReady\) redirect\("\/onboarding"\)/);
  assert.doesNotMatch(page, /iOS sign-in isn’t available yet/);
  assert.doesNotMatch(page, /Your account is shared between the website and the iOS app/);
  assert.doesNotMatch(page, /sign in on the website and iOS app with the same account/);
});
