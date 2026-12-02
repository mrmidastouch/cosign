import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  canFeatureCreatorAccount,
  CreatorProfileAccountsError,
  listPublicCreatorFeaturedAccounts,
  loadMyCreatorAccountSettings,
  saveMyFeaturedCreatorAccounts,
} from "../src/lib/supabase/creator-profile-accounts.ts";

const accountEditor = readFileSync(new URL(
  "../src/components/profile/creator-accounts-editor.tsx", import.meta.url,
), "utf8");

const profileId = "21000000-0000-0000-0000-000000000001";
const connectionA = "22000000-0000-0000-0000-000000000001";
const connectionB = "22000000-0000-0000-0000-000000000002";
const requestId = "23000000-0000-0000-0000-000000000001";

const connected = (overrides = {}) => ({
  connection_id: connectionA,
  platform: "instagram",
  display_handle: "@cosign_creator",
  provider_display_name: null,
  state: "healthy",
  ownership_verified_at: "2026-09-25T10:00:00Z",
  last_synced_at: "2026-09-25T10:00:00Z",
  is_featured: true,
  ...overrides,
});

function fakeClient(response) {
  const calls = [];
  return { calls, rpc: async (name, args) => {
    calls.push({ name, args });
    return response;
  } };
}

test("account settings parse only the safe verified fields from the owner RPC", async () => {
  const client = fakeClient({ data: {
    profile_revision: 7,
    connections: [{ ...connected(), provider_account_id: "must-not-reach-ui" }],
  }, error: null });
  const snapshot = await loadMyCreatorAccountSettings(client, profileId);
  assert.equal(snapshot.profile_revision, 7);
  assert.deepEqual(snapshot.connections, [connected()]);
  assert.deepEqual(client.calls, [{
    name: "get_my_creator_account_settings", args: { p_profile_id: profileId },
  }]);
});

test("account settings reject malformed rows and invalid profile IDs", async () => {
  let called = false;
  const client = { rpc: async () => { called = true; return { data: null, error: null }; } };
  await assert.rejects(loadMyCreatorAccountSettings(client, "bad"),
    (error) => error instanceof CreatorProfileAccountsError && error.operation === "invalid");
  assert.equal(called, false);
  client.rpc = async () => ({ data: { profile_revision: 1, connections: [{ ...connected(), platform: "fake" }] }, error: null });
  await assert.rejects(loadMyCreatorAccountSettings(client, profileId), /unavailable/i);
});

test("featured-account save pins the revision, request ID, and canonical selection", async () => {
  const client = fakeClient({ data: 8, error: null });
  const revision = await saveMyFeaturedCreatorAccounts(client, {
    profileId, expectedRevision: 7, requestId,
    connectionIds: [connectionB, connectionA],
  });
  assert.equal(revision, 8);
  assert.deepEqual(client.calls, [{
    name: "set_my_creator_featured_accounts_web",
    args: {
      p_profile_id: profileId, p_expected_revision: 7,
      p_request_id: requestId, p_connection_ids: [connectionA, connectionB],
    },
  }]);
});

test("stale featured-account edits surface only the named reload conflict", async () => {
  for (const failure of [{ code: "40001" }, { code: "P0001", message: "profile_changed" }]) {
    const client = fakeClient({ data: null, error: failure });
    await assert.rejects(saveMyFeaturedCreatorAccounts(client, {
      profileId, expectedRevision: 2, requestId, connectionIds: [connectionA],
    }), (error) => error instanceof CreatorProfileAccountsError && error.operation === "conflict");
  }
  for (const failure of [{ code: "P0001", message: "other" }, { code: "PGRST202" }]) {
    const client = fakeClient({ data: null, error: failure });
    await assert.rejects(saveMyFeaturedCreatorAccounts(client, {
      profileId, expectedRevision: 2, requestId, connectionIds: [connectionA],
    }), (error) => error instanceof CreatorProfileAccountsError && error.operation === "retryable");
    assert.deepEqual(client.calls.map(({ name }) => name), ["set_my_creator_featured_accounts_web"]);
  }
});

test("only active provider-verified account states can be newly featured", () => {
  assert.equal(canFeatureCreatorAccount(connected()), true);
  assert.equal(canFeatureCreatorAccount(connected({ state: "permission_limited" })), true);
  assert.equal(canFeatureCreatorAccount(connected({ ownership_verified_at: null })), false);
  assert.equal(canFeatureCreatorAccount(connected({ state: "disconnected" })), false);
});

test("connected-account mutations and reads stay pinned to the route owner", () => {
  assert.match(accountEditor,
    /createOwnerAccessClient\([\s\S]*?captureOwnerAccessToken\(client, ownerID\)/);
  assert.match(accountEditor,
    /onAuthStateChange\([\s\S]*?saveGuard\.invalidate\(\);[\s\S]*?pendingRef\.current = null/);
  assert.match(accountEditor,
    /return \(\) => \{\s*saveGuard\.invalidate\(\);\s*subscription\.unsubscribe\(\)/);

  const save = accountEditor.match(/async function performSave\(attempt: FeaturedAccountsAttempt\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(save, /const generation = saveGuard\.capture\(\)/);
  assert.match(save, /const scopedClient = await ownerClient\(\)/);
  assert.match(save, /saveMyFeaturedCreatorAccounts\(scopedClient, attempt\)/);
  assert.match(save, /saveGuard\.isCurrent\(generation\)/);

  const reload = accountEditor.match(/async function reload\(\) \{([\s\S]*?)\n  \}/)?.[1] ?? "";
  assert.match(reload, /const scopedClient = await ownerClient\(\)/);
  assert.match(reload, /loadMyCreatorAccountSettings\(scopedClient, profileId\)/);
  assert.match(reload, /saveGuard\.isCurrent\(generation\)/);

  for (const action of ["connectTikTok", "connectInstagram", "disconnectTikTok", "disconnectInstagram"]) {
    const body = accountEditor.match(new RegExp(`async function ${action}\\([\\s\\S]*?\\n  \\}`))?.[0] ?? "";
    assert.match(body, /const scopedClient = await ownerClient\(\)/, `${action} captures the route owner token`);
    assert.match(body, /scopedClient\.functions\.invoke\(/, `${action} uses its pinned client`);
    assert.match(body, /saveGuard\.isCurrent\(generation\)/, `${action} drops stale completions`);
    assert.doesNotMatch(body, /client\.functions\.invoke\(/);
  }
});

test("public profiles load only server-selected account names and survive pre-migration rollout", async () => {
  const client = fakeClient({ data: [
    { platform: "instagram", display_handle: "@selected" },
    { platform: "tiktok", display_handle: null, provider_display_name: "Studio Creator", provider_account_id: "secret" },
    { platform: "fake", display_handle: "@bad" },
  ], error: null });
  const accounts = await listPublicCreatorFeaturedAccounts(client, "creator");
  assert.deepEqual(accounts, [
    { platform: "instagram", display_handle: "@selected", provider_display_name: null },
    { platform: "tiktok", display_handle: null, provider_display_name: "Studio Creator" },
  ]);
  assert.deepEqual(client.calls, [{
    name: "list_public_creator_featured_accounts", args: { p_handle: "creator" },
  }]);
  client.rpc = async () => ({ data: null, error: { code: "PGRST202" } });
  assert.deepEqual(await listPublicCreatorFeaturedAccounts(client, "creator"), []);
});
