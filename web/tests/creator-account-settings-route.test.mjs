import assert from "node:assert/strict";
import test from "node:test";
import { resolveCreatorAccountSettingsEntry } from "../src/lib/creator-account-settings-route.ts";

const profileId = "21000000-0000-0000-0000-000000000001";

test("connected-account settings retain the confirmed Creator profile and server snapshot", async () => {
  const snapshot = { profile_revision: 7, connections: [] };
  let requestedProfileId;
  const entry = await resolveCreatorAccountSettingsEntry(
    async () => ({ kind: "creator_ready", profileId }),
    async (id) => { requestedProfileId = id; return snapshot; },
  );
  assert.equal(requestedProfileId, profileId);
  assert.deepEqual(entry, { kind: "ready", profileId, accounts: snapshot });
});

test("unfinished Creator setup does not read private connected accounts", async () => {
  let readAccounts = false;
  const entry = await resolveCreatorAccountSettingsEntry(
    async () => ({ kind: "identity_required", role: "creator" }),
    async () => { readAccounts = true; return {}; },
  );
  assert.deepEqual(entry, { kind: "not_ready" });
  assert.equal(readAccounts, false);
});

test("transient resume or account reads show retry instead of a missing page", async () => {
  assert.deepEqual(await resolveCreatorAccountSettingsEntry(
    async () => { throw new Error("temporary identity read failure"); },
    async () => ({}),
  ), { kind: "retry" });
  assert.deepEqual(await resolveCreatorAccountSettingsEntry(
    async () => ({ kind: "creator_ready", profileId }),
    async () => { throw new Error("temporary accounts read failure"); },
  ), { kind: "retry" });
});
