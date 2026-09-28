const assert = require("node:assert/strict");
const path = require("node:path");
const test = require("node:test");

const {
  beginCreatorSignup,
  beginBrandSignup,
  SignupIdentityMismatchError,
  SignupRoleConflictError,
} = require(path.join(
  process.env.COSIGN_SIGNUP_TEST_BUILD_DIR,
  "lib/supabase/onboarding.js",
));

function fakeClient({ rpcResult, rpcError = null, workspace, profile, profileError = null }) {
  const calls = [];
  return {
    calls,
    client: {
      async rpc(operation, parameters) {
        calls.push({ operation, parameters });
        return { data: rpcResult, error: rpcError };
      },
      from(table) {
        const filters = {};
        const query = {
          select(columns) {
            calls.push({ table, columns });
            return query;
          },
          eq(column, value) {
            filters[column] = value;
            return query;
          },
          async single() {
            calls.push({ table, filters: { ...filters } });
            return { data: table === "profiles" ? profile : workspace, error: table === "profiles" ? profileError : null };
          },
        };
        return query;
      },
    },
  };
}

test("creator signup confirms the stored identity before returning success", async () => {
  const { client, calls } = fakeClient({
    rpcResult: "creator-1",
    profile: { id: "creator-1", kind: "creator", handle: "sunny", display_name: "Sunny Day" },
  });
  assert.deepEqual(await beginCreatorSignup(client, { handle: " sunny ", displayName: " Sunny Day " }), {
    profileId: "creator-1",
  });
  assert.deepEqual(calls[0], {
    operation: "begin_creator_signup",
    parameters: { p_handle: "sunny", p_display_name: "Sunny Day" },
  });
  assert.deepEqual(calls.at(-1), { table: "profiles", filters: { id: "creator-1" } });
});

test("creator signup preserves the database rejection for a handle used by another account type", async () => {
  const duplicateHandle = Object.assign(new Error("duplicate key value violates unique constraint"), {
    code: "23505",
  });
  const { client, calls } = fakeClient({ rpcError: duplicateHandle });

  await assert.rejects(
    beginCreatorSignup(client, { handle: "brand_one", displayName: "New Creator" }),
    (error) => error === duplicateHandle,
  );
  assert.deepEqual(calls.map(({ operation }) => operation), ["begin_creator_signup"]);
});

test("creator signup gives a clear message when the account is assigned to Brand", async () => {
  const roleConflict = Object.assign(new Error("account_role_conflict"), { code: "P0001" });
  const { client, calls } = fakeClient({ rpcError: roleConflict });
  await assert.rejects(
    beginCreatorSignup(client, { handle: "creator_one", displayName: "Creator One" }),
    SignupRoleConflictError,
  );
  assert.equal(calls.length, 1);
});

test("creator retry with changed details cannot silently reuse a prior identity", async () => {
  const { client } = fakeClient({
    rpcResult: "creator-1",
    profile: { id: "creator-1", kind: "creator", handle: "original", display_name: "Original" },
  });
  await assert.rejects(
    beginCreatorSignup(client, { handle: "replacement", displayName: "Replacement" }),
    SignupIdentityMismatchError,
  );
});

test("brand signup resolves workspace to profile and verifies the saved identity", async () => {
  const { client, calls } = fakeClient({
    rpcResult: "workspace-1",
    workspace: { id: "workspace-1", profile_id: "brand-1" },
    profile: { id: "brand-1", kind: "brand", handle: "lumen", display_name: "Lumen Skin" },
  });
  assert.deepEqual(await beginBrandSignup(client, { handle: "lumen", displayName: "Lumen Skin" }), {
    workspaceId: "workspace-1", profileId: "brand-1",
  });
  assert.deepEqual(calls.at(-1), { table: "profiles", filters: { id: "brand-1" } });
});

test("brand signup preserves the database rejection for a handle used by another account type", async () => {
  const duplicateHandle = Object.assign(new Error("duplicate key value violates unique constraint"), {
    code: "23505",
  });
  const { client, calls } = fakeClient({ rpcError: duplicateHandle });

  await assert.rejects(
    beginBrandSignup(client, { handle: "creator_one", displayName: "New Brand" }),
    (error) => error === duplicateHandle,
  );
  assert.deepEqual(calls.map(({ operation }) => operation), ["begin_brand_signup"]);
});

test("brand signup gives a clear message when the account is assigned to Creator", async () => {
  const roleConflict = Object.assign(new Error("account_role_conflict"), { code: "P0001" });
  const { client, calls } = fakeClient({ rpcError: roleConflict });
  await assert.rejects(
    beginBrandSignup(client, { handle: "brand_one", displayName: "Brand One" }),
    SignupRoleConflictError,
  );
  assert.equal(calls.length, 1);
});

test("brand retry with the same handle but changed name reports the stored difference", async () => {
  const { client } = fakeClient({
    rpcResult: "workspace-1",
    workspace: { id: "workspace-1", profile_id: "brand-1" },
    profile: { id: "brand-1", kind: "brand", handle: "lumen", display_name: "Lumen Skin" },
  });
  await assert.rejects(
    beginBrandSignup(client, { handle: "lumen", displayName: "New Name" }),
    SignupIdentityMismatchError,
  );
});

test("a profile read failure never becomes signup success", async () => {
  const failure = new Error("profile read unavailable");
  const { client } = fakeClient({ rpcResult: "creator-1", profile: null, profileError: failure });
  await assert.rejects(beginCreatorSignup(client, { handle: "sunny", displayName: "Sunny" }), failure);
});
