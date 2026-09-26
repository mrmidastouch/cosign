import assert from "node:assert/strict";
import test from "node:test";
import { appearanceSettingsBackHref } from "../src/lib/appearance-settings-route.ts";
import { loadAppearance, saveAppearance } from "../src/lib/supabase/appearance.ts";

const userId = "10000000-0000-0000-0000-000000000001";

test("appearance reads only the signed-in owner's preference", async () => {
  let query;
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: (table) => ({ select: (columns) => ({ eq: (key, value) => {
      query = { table, columns, key, value };
      return { maybeSingle: async () => ({ data: { appearance: "dark" }, error: null }) };
    } }) }),
  };
  assert.equal(await loadAppearance(client), "dark");
  assert.deepEqual(query, {
    table: "user_preferences", columns: "appearance", key: "user_id", value: userId,
  });
});

test("appearance save requires a confirmed matching server value", async () => {
  let write;
  let returned = "light";
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: (table) => ({ upsert: (payload, options) => {
      write = { table, payload, options };
      return { select: () => ({ single: async () => ({
        data: { appearance: returned }, error: null,
      }) }) };
    } }),
  };
  assert.equal(await saveAppearance(client, "light"), "light");
  assert.deepEqual(write, {
    table: "user_preferences",
    payload: { user_id: userId, appearance: "light" },
    options: { onConflict: "user_id" },
  });
  returned = "dark";
  await assert.rejects(saveAppearance(client, "light"), /not confirmed/);
  await assert.rejects(saveAppearance(client, "unknown"), /Invalid/);
});

test("appearance load rejects an unknown persisted value", async () => {
  const client = {
    auth: { getUser: async () => ({ data: { user: { id: userId } }, error: null }) },
    from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({
      data: { appearance: "unexpected" }, error: null,
    }) }) }) }),
  };
  await assert.rejects(loadAppearance(client), /not confirmed/);
});

test("appearance reads and writes stop without a signed-in user", async () => {
  let called = false;
  const client = {
    auth: { getUser: async () => ({ data: { user: null }, error: null }) },
    from: () => { called = true; throw new Error("Unexpected table access"); },
  };
  await assert.rejects(loadAppearance(client), /Authentication is required/);
  await assert.rejects(saveAppearance(client, "dark"), /Authentication is required/);
  assert.equal(called, false);
});

test("appearance settings returns Creator to the Office", () => {
  assert.equal(appearanceSettingsBackHref("creator"), "/app/creator/office");
});

test("appearance settings preserves a validated Brand workspace on return", () => {
  const workspaceId = "10000000-0000-0000-0000-000000000001";
  assert.equal(
    appearanceSettingsBackHref("brand", workspaceId),
    `/app/brand/desk?workspace=${workspaceId}`,
  );
});

test("appearance settings never reflects an untrusted return path", () => {
  assert.equal(appearanceSettingsBackHref("brand", "/attacker.example"), "/app/brand/desk");
  assert.equal(appearanceSettingsBackHref("other", "/attacker.example"), "/app");
});
