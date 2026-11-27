const assert = require("node:assert/strict");
const test = require("node:test");
const { getPublishedProfile, getPublishedAvatarUrl } = require(
  `${process.env.COSIGN_PUBLIC_PROFILE_BUILD_DIR}/lib/supabase/public-profiles.js`,
);

function mockClient(rows) {
  const calls = [];
  return {
    calls,
    async rpc(name, args) {
      calls.push({ rpc: name, args });
      return { data: [], error: null };
    },
    from(table) {
      const call = { table };
      calls.push(call);
      const query = {
        select(columns) { call.columns = columns; return query; },
        eq(column, value) { call[column] = value; return query; },
        ilike(column, value) { call[`ilike_${column}`] = value; return query; },
        not(column, operator, value) { call.not = [column, operator, value]; return query; },
        async maybeSingle() { return rows[table] ?? { data: null, error: null }; },
      };
      return query;
    },
  };
}

test("missing or unpublished handle exposes no details", async () => {
  const client = mockClient({});
  assert.equal(await getPublishedProfile(client, "unpublished"), null);
  assert.deepEqual(client.calls, [{
    table: "profiles",
    columns: "id,kind,handle,display_name,avatar_path,bio,published_at",
    ilike_handle: "unpublished",
    not: ["published_at", "is", null],
  }]);
  assert.equal(await getPublishedProfile(client, " bad "), null);
  assert.equal(client.calls.length, 1);

  const inconsistent = mockClient({ profiles: { data: {
    id: "unpublished-id", kind: "creator", handle: "unpublished",
    display_name: "Draft", avatar_path: null, bio: null, published_at: null,
  }, error: null } });
  assert.equal(await getPublishedProfile(inconsistent, "unpublished"), null);
  assert.equal(inconsistent.calls.length, 1);
});

test("published Creator uses explicit public columns and fixed detail ID", async () => {
  const client = mockClient({
    profiles: { data: {
      id: "profile-id", kind: "creator", handle: "creator", display_name: "Creator",
      avatar_path: null, bio: "Bio", published_at: "2026-09-25T00:00:00Z",
      owner_user_id: "must-never-leak",
    }, error: null },
    creator_profile_details: { data: {
      experience: "experienced", campaign_types: ["ugc"], niches: ["Beauty"],
      creative_signature: ["Warm"], work_example_urls: ["https://example.com/work"],
    }, error: null },
  });
  const profile = await getPublishedProfile(client, "creator");
  assert.equal(profile.kind, "creator");
  assert.equal(Object.hasOwn(profile, "owner_user_id"), false);
  assert.deepEqual(client.calls[1], {
    table: "creator_profile_details",
    columns: "experience,campaign_types,niches,creative_signature,work_example_urls",
    profile_id: "profile-id",
  });
  assert.deepEqual(client.calls[2], {
    rpc: "list_public_creator_featured_accounts",
    args: { p_handle: "creator" },
  });
  assert.deepEqual(profile.details.featured_accounts, []);
});

test("public profile lookup is case-insensitive, exact, and uses the stored handle for account details", async () => {
  const client = mockClient({
    profiles: { data: {
      id: "profile-id", kind: "creator", handle: "Mixed%_*\\Case", display_name: "Creator",
      avatar_path: null, bio: "Bio", published_at: "2026-09-25T00:00:00Z",
    }, error: null },
    creator_profile_details: { data: {
      experience: "experienced", campaign_types: ["ugc"], niches: ["Beauty"],
      creative_signature: ["Warm"], work_example_urls: [],
    }, error: null },
  });

  const profile = await getPublishedProfile(client, "mIxEd%_*\\cAsE");
  assert.equal(profile.handle, "Mixed%_*\\Case");
  assert.deepEqual(client.calls[0], {
    table: "profiles",
    columns: "id,kind,handle,display_name,avatar_path,bio,published_at",
    ilike_handle: "mIxEd\\%\\_\\*\\\\cAsE",
    not: ["published_at", "is", null],
  });
  assert.deepEqual(client.calls[2], {
    rpc: "list_public_creator_featured_accounts",
    args: { p_handle: "Mixed%_*\\Case" },
  });
});

test("published Brand requires finalized details; database failures are not 404s", async () => {
  const identity = { data: {
    id: "brand-id", kind: "brand", handle: "brand", display_name: "Brand",
    avatar_path: null, bio: null, published_at: "2026-09-25T00:00:00Z",
  }, error: null };
  const client = mockClient({ profiles: identity, brand_profile_details: { data: null, error: null } });
  await assert.rejects(getPublishedProfile(client, "brand"), /missing its finalized details/);
  const failed = mockClient({ profiles: { data: null, error: new Error("network unavailable") } });
  await assert.rejects(getPublishedProfile(failed, "brand"), /network unavailable/);
});

test("avatar signs only the selected published object's path", async () => {
  let signed;
  const client = { storage: { from(bucket) { return { async createSignedUrl(name, seconds) {
    signed = { bucket, name, seconds };
    return { data: { signedUrl: "https://cdn.example.test/signed" }, error: null };
  } }; } } };
  const profile = { kind: "creator", id: "11111111-1111-1111-1111-111111111111",
    avatar_path: "public-profile-media/11111111-1111-1111-1111-111111111111/22222222-2222-2222-2222-222222222222.png" };
  assert.equal(await getPublishedAvatarUrl(client, profile), "https://cdn.example.test/signed");
  assert.deepEqual(signed, { bucket: "public-profile-media",
    name: "11111111-1111-1111-1111-111111111111/22222222-2222-2222-2222-222222222222.png", seconds: 300 });
  profile.avatar_path = "public-profile-media/other-profile/22222222-2222-2222-2222-222222222222.png";
  signed = null;
  assert.equal(await getPublishedAvatarUrl(client, profile), null);
  assert.equal(signed, null);
  profile.avatar_path = `public-profile-media/${profile.id}/${"-".repeat(36)}.png`;
  assert.equal(await getPublishedAvatarUrl(client, profile), null);
  assert.equal(signed, null);
});
