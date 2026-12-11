import assert from "node:assert/strict";
import test from "node:test";
import {
  clearProfileSaveAttempt, profileSaveStorageKey, readBrandProfileSaveAttempt,
  readCreatorProfileSaveAttempt, storeProfileSaveAttempt,
} from "../src/lib/profile-save-attempt.ts";

const owner = "af310000-0000-4000-8000-000000000001";
const profile = "af310000-0000-4000-8000-000000000002";
const workspace = "af310000-0000-4000-8000-000000000003";
const requestId = "af310000-0000-4000-8000-000000000004";
const other = "af310000-0000-4000-8000-000000000005";
const common = {
  profile_id: profile, display_name: "Disposable profile", handle: "profile-qa", campaign_types: ["ugc"],
  expectedRevision: 7, requestId,
};
const creator = { ...common, avatar_path: null, bio: null, experience: "Creates product videos",
  niches: ["Beauty"], creative_signature: ["Editing", "Narration", "Lighting"],
  work_example_urls: ["https://example.test/one", "https://example.test/two", "https://example.test/three"] };
const brand = { ...common, avatar_path: `brand-public-media/${profile}/${other}.webp`, website: null,
  years_in_business: 3, industry: "Beauty", about: null, partnership_goal: "Find product creators" };

function sessionStorageFor(t) {
  const items = new Map();
  const previous = globalThis.window;
  globalThis.window = { sessionStorage: {
    getItem: (key) => items.get(key) ?? null,
    setItem: (key, value) => items.set(key, value),
    removeItem: (key) => items.delete(key),
  } };
  t.after(() => { if (previous) globalThis.window = previous; else delete globalThis.window; });
  return items;
}

test("Creator and Brand saves retain the same input, image path, revision and request ID", (t) => {
  sessionStorageFor(t);
  const creatorKey = profileSaveStorageKey(owner, profile);
  const brandKey = profileSaveStorageKey(owner.toUpperCase(), profile, workspace);
  storeProfileSaveAttempt(creatorKey, creator);
  storeProfileSaveAttempt(brandKey, brand);
  assert.deepEqual(readCreatorProfileSaveAttempt(creatorKey, profile), creator);
  assert.deepEqual(readBrandProfileSaveAttempt(profileSaveStorageKey(owner, profile, workspace), profile), brand);
  assert.equal(readCreatorProfileSaveAttempt(brandKey, profile), null);
  assert.equal(readBrandProfileSaveAttempt(creatorKey, profile), null);
});

test("profile save recovery is scoped to the account, profile and Brand workspace", (t) => {
  const items = sessionStorageFor(t);
  const key = profileSaveStorageKey(owner, profile, workspace);
  storeProfileSaveAttempt(key, brand);
  assert.equal(readBrandProfileSaveAttempt(key, other), null);
  for (const otherKey of [profileSaveStorageKey(other, profile, workspace), profileSaveStorageKey(owner, profile, other)]) {
    assert.equal(readBrandProfileSaveAttempt(otherKey, profile), null);
    items.set(otherKey, items.get(key));
    assert.equal(readBrandProfileSaveAttempt(otherKey, profile), null);
  }
});

test("a late confirmation cannot clear another attempt and malformed storage cannot restore a save", (t) => {
  const items = sessionStorageFor(t);
  const key = profileSaveStorageKey(owner, profile);
  storeProfileSaveAttempt(key, creator);
  clearProfileSaveAttempt(key, other);
  assert.ok(readCreatorProfileSaveAttempt(key, profile));
  clearProfileSaveAttempt(key, requestId);
  assert.equal(items.has(key), false);
  for (const corrupt of ["not json", JSON.stringify({ scope: key, attempt: { ...creator, expectedRevision: 0 } }),
    JSON.stringify({ scope: key, attempt: { ...creator, work_example_urls: [null] } })]) {
    items.set(key, corrupt);
    assert.equal(readCreatorProfileSaveAttempt(key, profile), null);
  }
});
