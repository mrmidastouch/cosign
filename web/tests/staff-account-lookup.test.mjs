import assert from "node:assert/strict";
import test from "node:test";
import {
  searchStaffAccountProfiles,
  StaffAccountLookupError,
} from "../src/lib/supabase/staff-account-lookup.ts";

const timestamp = "2026-11-05T12:00:00.000Z";
const id = (n) => `62000000-0000-0000-0000-${String(n).padStart(12, "0")}`;

function profile(index, extra = {}) {
  return {
    profile_id: id(index),
    kind: index % 2 ? "creator" : "brand",
    handle: `profile-${index}`,
    display_name: `Profile ${String(index).padStart(2, "0")}`,
    published: index % 2 === 0,
    created_at: timestamp,
    ...extra,
  };
}

function fakeClient(response) {
  const calls = [];
  return {
    calls,
    rpc: async (name, args) => {
      calls.push({ name, args });
      return response;
    },
  };
}

test("account lookup requests a bounded page and projects only approved profile fields", async () => {
  const client = fakeClient({
    data: Array.from({ length: 21 }, (_, index) => profile(index + 1, { owner_email: "private@example.test" })),
    error: null,
  });
  const page = await searchStaffAccountProfiles(client, {
    query: "  studio  ", kind: "brand", afterName: null, afterId: null,
  });
  assert.equal(page.profiles.length, 20);
  assert.equal(page.hasMore, true);
  assert.deepEqual(page.nextCursor, { name: "Profile 20", id: id(20) });
  assert.deepEqual(Object.keys(page.profiles[0]).sort(), [
    "created_at", "display_name", "handle", "kind", "profile_id", "published",
  ]);
  assert.equal("owner_email" in page.profiles[0], false);
  assert.deepEqual(client.calls, [{
    name: "search_staff_account_profiles",
    args: {
      p_query: "studio", p_kind: "brand", p_after_name: null, p_after_id: null, p_limit: 21,
    },
  }]);
});

test("account lookup validates search terms and paired cursors before calling RPC", async () => {
  const client = fakeClient({ data: [], error: null });
  for (const input of [
    { query: "ab", kind: null, afterName: null, afterId: null },
    { query: "four chars", kind: "staff", afterName: null, afterId: null },
    { query: "profile", kind: null, afterName: "Profile 02", afterId: null },
    { query: "profile", kind: null, afterName: "Profile 02", afterId: "not-a-uuid" },
  ]) {
    await assert.rejects(searchStaffAccountProfiles(client, input),
      (error) => error instanceof StaffAccountLookupError && error.operation === "invalid");
  }
  assert.equal(client.calls.length, 0);
});

test("account lookup rejects malformed or duplicate server rows and maps access errors safely", async () => {
  const client = fakeClient({ data: [profile(1, { created_at: "not-a-date" })], error: null });
  const input = { query: "profile", kind: null, afterName: null, afterId: null };
  await assert.rejects(searchStaffAccountProfiles(client, input),
    (error) => error instanceof StaffAccountLookupError && error.operation === "retryable");

  client.rpc = async () => ({ data: [profile(1), profile(1)], error: null });
  await assert.rejects(searchStaffAccountProfiles(client, input),
    (error) => error instanceof StaffAccountLookupError && error.operation === "retryable");

  client.rpc = async () => ({ data: null, error: { code: "42501", message: "private staff grant" } });
  await assert.rejects(searchStaffAccountProfiles(client, input),
    (error) => error instanceof StaffAccountLookupError
      && error.operation === "denied"
      && !error.message.includes("private staff grant"));
});
