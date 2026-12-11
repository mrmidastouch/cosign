import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { createProfileEditorSaveGuard, isRetryableOwnerCheckError, isUnsentProfileConflict, withProfileSaveTimeout } from "../src/lib/profile-editor-save-guard.mjs";

const editor = readFileSync(new URL("../src/components/profile/profile-editor.tsx", import.meta.url), "utf8");
const creatorPage = readFileSync(new URL("../src/app/app/creator/profile/edit/page.tsx", import.meta.url), "utf8");
const brandPage = readFileSync(new URL("../src/app/app/brand/profile/edit/page.tsx", import.meta.url), "utf8");

function deferred() {
  let resolve;
  const promise = new Promise((done) => { resolve = done; });
  return { promise, resolve };
}

test("a stalled save becomes retryable and a late completion cannot resume its caller", async () => {
  const response = deferred();
  let continued = false;
  const save = (async () => {
    await withProfileSaveTimeout(response.promise, 10);
    continued = true;
  })();
  await assert.rejects(save, /profile_save_timeout/);
  response.resolve("late receipt");
  await Promise.resolve();
  assert.equal(continued, false);
  assert.equal(await withProfileSaveTimeout(Promise.resolve("confirmed"), 100), "confirmed");
});

test("only an unsent stale edit conflicts before the write", () => {
  assert.equal(isUnsentProfileConflict("ready", 12, 11), true);
  assert.equal(isUnsentProfileConflict("ready", 11, 11), false);
  assert.equal(isUnsentProfileConflict("uncertain", 12, 11), false);
});

test("transient owner checks are retryable while invalid sessions still require reauthentication", () => {
  assert.equal(isRetryableOwnerCheckError({ name: "AuthRetryableFetchError", status: 0 }), true);
  assert.equal(isRetryableOwnerCheckError({ name: "AuthApiError", status: 503 }), true);
  assert.equal(isRetryableOwnerCheckError({ name: "AuthApiError", status: 401 }), false);
  assert.equal(isRetryableOwnerCheckError(null), false);
  for (const error of ["ownerError", "savedOwnerError"]) {
    assert.equal((editor.match(new RegExp(`isRetryableOwnerCheckError\\(${error}\\)`, "g")) ?? []).length, 2);
  }
});

test("identity changes and unmount discard a late profile-save response", async () => {
  for (const invalidation of ["identity change", "unmount"]) {
    const guard = createProfileEditorSaveGuard();
    const response = deferred();
    const generation = guard.capture();
    let applied = false;
    const pending = response.promise.then(() => {
      if (guard.isCurrent(generation)) applied = true;
    });

    guard.invalidate();
    response.resolve();
    await pending;
    assert.equal(applied, false, `late save after ${invalidation} must be ignored`);
  }
});

test("Creator and Brand saves verify the original owner before and after the RPC", () => {
  for (const name of ["Creator", "Brand"]) {
    const section = editor.match(new RegExp(`export function ${name}ProfileEditor[\\s\\S]*?\\n}\\n\\n(?:function ChoicePicker|function CopyProfileLink)`))?.[0] ?? "";
    const save = section.match(/async function performSave\([\s\S]*?\n  \}/)?.[0] ?? "";
    assert.match(save, /const generation = guard\.capture\(\)/);
    assert.equal((save.match(/client\.auth\.getUser\(\)/g) ?? []).length, 2,
      `${name} save validates the authenticated owner on both sides of the write`);
    assert.match(save, /owner\.user\?\.id\.toLowerCase\(\) !== expectedUserId\.toLowerCase\(\)/);
    assert.match(save, /savedOwner\.user\?\.id\.toLowerCase\(\) !== expectedUserId\.toLowerCase\(\)/);
    assert.match(save, /if \(!guard\.isCurrent\(generation\)\) return;/);
    assert.match(save, /const scopedClient = await withProfileSaveTimeout\(ownerClient\(\)\);\s*if \(!guard\.isCurrent\(generation\)\) return;[\s\S]*?saveMy(?:Creator|Brand)Profile\(scopedClient, attempt\)/,
      `${name} mutation uses the token captured for the routed owner`);
    assert.doesNotMatch(save, /saveMy(?:Creator|Brand)Profile\(client, attempt\)/);
  }
});

test("profile media uses the same owner-pinned client and drops stale upload results", () => {
  assert.match(editor, /createOwnerAccessClient\([\s\S]*?captureOwnerAccessToken\(client, expectedUserId\)/);
  const avatar = editor.match(/function AvatarField\([\s\S]*?\n}\n\nexport function CreatorProfileEditor/)?.[0] ?? "";
  assert.match(avatar, /const uploadGeneration = guard\.capture\(\)/);
  assert.match(avatar, /const scopedClient = await ownerClient\(\)/);
  assert.match(avatar, /uploadAndRegisterProfileMedia\(scopedClient, pending\.plan, pending\.file\)/);
  assert.match(avatar, /createProfileMediaPreviewUrl\(scopedClient, savedPath\)/);
  assert.equal((avatar.match(/guard\.isCurrent\(uploadGeneration\)/g) ?? []).length, 5,
    "identity changes fence capture, upload, preview, error, and busy-state completions");
});

test("Creator profile save blocks a same-tick duplicate before the state update renders", () => {
  const section = editor.match(/export function CreatorProfileEditor[\s\S]*?\n}\n\nfunction ChoicePicker/)?.[0] ?? "";
  assert.match(section, /const saveInFlightRef = useRef\(false\)/);
  const save = section.match(/async function performSave\([\s\S]*?\n  \}/)?.[0] ?? "";
  assert.match(save, /if \(saveInFlightRef\.current\) return;\s*saveInFlightRef\.current = true;/);
  assert.match(save, /finally \{\s*saveInFlightRef\.current = false;\s*\}/);
  assert.match(save, /const generation = guard\.capture\(\)/);
  assert.match(save, /if \(!guard\.isCurrent\(generation\)\) return;/);
});

test("profile editor auth changes, scope changes, and unmount invalidate pending saves", () => {
  assert.match(editor, /onAuthStateChange\([\s\S]*?guard\.invalidate\(\);\s*window\.location\.reload\(\)/);
  assert.match(editor, /return \(\) => \{\s*guard\.invalidate\(\);\s*listener\.subscription\.unsubscribe\(\)/);
  assert.match(editor, /\}, \[client, expectedUserId, guard, scope\]\)/);
});

test("Creator and Brand editor routes pin component state to authenticated identity and profile scope", () => {
  assert.match(creatorPage, /if \(auth\.status !== "authenticated"\)[\s\S]*?const expectedUserId = auth\.user\.id/);
  assert.match(creatorPage, /CreatorProfileEditor key=\{`\$\{expectedUserId\}:\$\{profile\.profile_id\}`\} expectedUserId=\{expectedUserId\}/);
  assert.match(brandPage, /if \(auth\.status !== "authenticated"\)[\s\S]*?const expectedUserId = auth\.user\.id/);
  assert.match(brandPage, /BrandProfileEditor key=\{`\$\{expectedUserId\}:\$\{resume\.workspaceId\}:\$\{profile\.profile_id\}`\}/);
  assert.match(brandPage, /expectedUserId=\{expectedUserId\}/);
});
