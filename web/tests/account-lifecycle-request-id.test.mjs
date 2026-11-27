import assert from "node:assert/strict";
import test from "node:test";
import {
  clearAccountLifecycleRequestId,
  clearAccountLifecycleRequestIds,
  getOrCreateAccountLifecycleRequestId,
  hasPendingAccountLifecycleRequestId,
} from "../src/lib/account-lifecycle-request-id.mjs";

const first = "00000000-0000-4000-8000-000000000001";
const second = "00000000-0000-4000-8000-000000000002";

function storageFixture() {
  const values = new Map();
  return {
    getItem: (key) => values.get(key) ?? null,
    setItem: (key, value) => values.set(key, value),
    removeItem: (key) => values.delete(key),
    values,
  };
}

test("uncertain exports and deletion requests reuse the exact scoped request ID", () => {
  const storage = storageFixture();
  let generated = 0;
  const makeId = () => [first, second][generated++];

  assert.equal(getOrCreateAccountLifecycleRequestId(storage, "user-a", "export", makeId), first);
  assert.equal(getOrCreateAccountLifecycleRequestId(storage, "user-a", "export", makeId), first);
  assert.equal(getOrCreateAccountLifecycleRequestId(storage, "user-a", "request-deletion", makeId), second);
  assert.equal(generated, 2);
});

test("confirmed completion clears only the matching attempt so the next export is new", () => {
  const storage = storageFixture();
  let next = first;
  getOrCreateAccountLifecycleRequestId(storage, "user-a", "export", () => next);
  assert.equal(hasPendingAccountLifecycleRequestId(storage, "user-a", "export"), true);
  clearAccountLifecycleRequestId(storage, "user-a", "export", first);
  assert.equal(hasPendingAccountLifecycleRequestId(storage, "user-a", "export"), false);

  next = second;
  assert.equal(getOrCreateAccountLifecycleRequestId(storage, "user-a", "export", () => next), second);
});

test("request IDs are isolated by account and stale storage values are replaced", () => {
  const storage = storageFixture();
  storage.setItem("cosign:account-lifecycle:v1:user-a:export", "not-a-uuid");
  assert.equal(getOrCreateAccountLifecycleRequestId(storage, "user-a", "export", () => first), first);
  assert.equal(getOrCreateAccountLifecycleRequestId(storage, "user-b", "export", () => second), second);
  clearAccountLifecycleRequestIds(storage, "user-a");
  assert.equal(storage.getItem("cosign:account-lifecycle:v1:user-a:export"), null);
  assert.equal(storage.getItem("cosign:account-lifecycle:v1:user-b:export"), second);
});

test("invalid scopes and IDs are rejected", () => {
  const storage = storageFixture();
  assert.throws(() => getOrCreateAccountLifecycleRequestId(storage, "user-a", "delete-now", () => first), /scope is invalid/);
  assert.throws(() => getOrCreateAccountLifecycleRequestId(storage, "user-a", "export", () => "bad"), /request ID is invalid/);
});
