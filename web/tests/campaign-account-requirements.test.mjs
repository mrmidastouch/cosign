import assert from "node:assert/strict";
import test from "node:test";
import {
  invalidMultiAccountPlatforms, multiAccountPlatformOptions,
} from "../src/lib/campaign-account-requirements.ts";

const form = (overrides = {}) => ({
  kind: "ugc",
  requiredPlatform: "Instagram",
  requiredTwoAccountPlatforms: [],
  ...overrides,
});

test("a previous two-account selection remains visible after the required platform changes", () => {
  const changed = form({ requiredPlatform: "TikTok", requiredTwoAccountPlatforms: ["instagram"] });
  assert.deepEqual(multiAccountPlatformOptions(changed), ["tiktok", "instagram"]);
  assert.deepEqual(invalidMultiAccountPlatforms(changed), ["instagram"]);
});

test("the visible stale selection clears cleanly and the replacement can be selected", () => {
  const corrected = form({ requiredPlatform: "TikTok", requiredTwoAccountPlatforms: ["tiktok"] });
  assert.deepEqual(multiAccountPlatformOptions(corrected), ["tiktok"]);
  assert.deepEqual(invalidMultiAccountPlatforms(corrected), []);
});

test("format-specific invalid selections stay visible and can be corrected", () => {
  const shop = form({ kind: "tiktok_shop", requiredPlatform: "",
    requiredTwoAccountPlatforms: ["instagram"] });
  assert.deepEqual(multiAccountPlatformOptions(shop), ["tiktok_shop", "instagram"]);
  assert.deepEqual(invalidMultiAccountPlatforms(shop), ["instagram"]);

  const meta = form({ kind: "meta_ads", requiredPlatform: "",
    requiredTwoAccountPlatforms: ["youtube"] });
  assert.deepEqual(multiAccountPlatformOptions(meta), ["instagram", "facebook", "youtube"]);
  assert.deepEqual(invalidMultiAccountPlatforms(meta), ["youtube"]);
});
