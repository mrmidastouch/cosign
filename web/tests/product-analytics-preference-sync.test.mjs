import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { isProductAnalyticsPreferenceChange } from "../src/lib/product-analytics-preference-sync.ts";

const userId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const validChange = {
  type: "product_analytics_preference_changed",
  userId,
  role: "creator",
  enabled: false,
};

test("analytics consent changes match the signed-in owner and role", () => {
  assert.equal(isProductAnalyticsPreferenceChange(validChange, userId.toUpperCase(), "creator"), true);
  assert.equal(isProductAnalyticsPreferenceChange(validChange, userId, "brand"), false);
  assert.equal(isProductAnalyticsPreferenceChange({ ...validChange, userId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb" }, userId, "creator"), false);
  assert.equal(isProductAnalyticsPreferenceChange({ ...validChange, enabled: "false" }, userId, "creator"), false);
  assert.equal(isProductAnalyticsPreferenceChange({ ...validChange, userId: "not-a-user" }, userId, "creator"), false);
  assert.equal(isProductAnalyticsPreferenceChange(null, userId, "creator"), false);
});

test("the settings publish only confirmed consent and workspace trackers subscribe", () => {
  const settings = readFileSync(new URL("../src/components/settings/product-analytics-settings.tsx", import.meta.url), "utf8");
  const provider = readFileSync(new URL("../src/components/analytics/product-analytics-provider.tsx", import.meta.url), "utf8");
  const sync = readFileSync(new URL("../src/lib/supabase/product-analytics.ts", import.meta.url), "utf8");
  assert.match(settings, /save: \(attempt\) => runWithOwnerAccess\(client, userId, \(ownerClient\) =>/);
  assert.match(settings, /const confirmed = await services\.save\(saveAttempt\)/);
  assert.match(settings, /publishProductAnalyticsPreferenceChange\(\{/);
  assert.match(provider, /subscribeToProductAnalyticsPreferenceChanges\(userId, role/);
  assert.match(provider, /preferenceGeneration\.current\+\+/);
  assert.match(sync, /new BroadcastChannel\(preferenceChangeChannel\)/);
  assert.match(sync, /window\.dispatchEvent\(new CustomEvent/);
});

test("re-enabling consent records the current route once without duplicate sync events", () => {
  const provider = readFileSync(new URL("../src/components/analytics/product-analytics-provider.tsx", import.meta.url), "utf8");
  assert.match(provider, /const confirmedConsent = useRef<boolean \| null>\(null\)/);
  assert.match(provider, /if \(confirmedConsent\.current !== enabled\) \{\s*confirmedConsent\.current = enabled;\s*lastPageView\.current = null;\s*\}/);
  assert.match(provider, /const view = `\$\{pathname\}:\$\{routeKey\}`;\s*if \(lastPageView\.current === view\) return;/);
});
