import assert from "node:assert/strict";
import test from "node:test";

import {
  accountDeletionStorageObjectURL,
  isPinnedStagingTarget,
  readBoundedRequestBody,
} from "../../_shared/account-deletion-worker.mjs";

const stagingURL = "https://uezrfdruqotvwzlzglqi.supabase.co";

test("account deletion targets only the exact Staging origin", () => {
  assert.equal(isPinnedStagingTarget("staging", `${stagingURL}/`), true);
  assert.equal(isPinnedStagingTarget("production", `${stagingURL}/`), false);
  assert.equal(isPinnedStagingTarget("staging", "https://attacker.example/"), false);
  assert.equal(isPinnedStagingTarget("staging", `${stagingURL}/other`), false);
  assert.equal(isPinnedStagingTarget("staging", `${stagingURL}/?target=production`), false);
});

test("Storage object keys are encoded without changing path hierarchy", () => {
  assert.equal(
    accountDeletionStorageObjectURL("public-profile-media", "creator-1/photo one.png"),
    `${stagingURL}/storage/v1/object/public-profile-media/creator-1/photo%20one.png`,
  );
  assert.equal(
    accountDeletionStorageObjectURL("brand-public-media", "品牌/logo%2Ffinal.png"),
    `${stagingURL}/storage/v1/object/brand-public-media/%E5%93%81%E7%89%8C/logo%252Ffinal.png`,
  );
});

test("malformed keys cannot escape their allowlisted Storage object path", () => {
  for (const objectName of ["../other-owner/file.png", "creator/../other-owner.png", "creator/./file.png"]) {
    assert.throws(
      () => accountDeletionStorageObjectURL("public-profile-media", objectName),
      { message: "invalid_storage_manifest" },
    );
  }
});

test("manifest bucket and key shape are validated before a delete URL is built", () => {
  for (const [bucket, objectName] of [
    ["avatars", "creator/file.png"],
    ["public-profile-media", ""],
    ["public-profile-media", "/creator/file.png"],
    ["public-profile-media", "creator//file.png"],
    ["public-profile-media", "creator/"],
  ]) {
    assert.throws(
      () => accountDeletionStorageObjectURL(bucket, objectName),
      { message: "invalid_storage_manifest" },
    );
  }
});

test("worker request bodies are read only up to the configured byte limit", async () => {
  const request = new Request("https://worker.example", { method: "POST", body: "{}" });
  assert.equal(await readBoundedRequestBody(request, 16), "{}");

  const oversized = new Request("https://worker.example", {
    method: "POST",
    body: "x".repeat(1024 * 1024),
  });
  await assert.rejects(readBoundedRequestBody(oversized, 16), { message: "invalid_request" });
});
