const assert = require("node:assert/strict");
const path = require("node:path");
const test = require("node:test");

const {
  loadCreatorOnboardingResume,
  loadBrandOnboardingResume,
} = require(path.join(
  process.env.COSIGN_RESUME_TEST_BUILD_DIR,
  "lib/supabase/onboarding-resume.js",
));
const { loadAccountSignupIdentities } = require(path.join(
  process.env.COSIGN_RESUME_TEST_BUILD_DIR,
  "lib/supabase/onboarding.js",
));

function fakeClient({
  userId = "owner-1",
  creator = null,
  brands = [],
  memberBrands = [],
  brandMemberships = [],
  profiles = {},
  creatorDrafts = {},
  brandDrafts = {},
  staffAccount = false,
  staffRpcError = null,
} = {}) {
  const calls = [];
  const client = {
    rpc(name) {
      calls.push({ rpc: name });
      if (name !== "has_current_staff_account") {
        return Promise.resolve({ data: null, error: new Error(`Unexpected RPC ${name}`) });
      }
      return Promise.resolve({ data: staffAccount, error: staffRpcError });
    },
    auth: {
      getUser: async () => ({ data: { user: userId ? { id: userId } : null }, error: null }),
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
        in(column, values) {
          filters[column] = values;
          return query;
        },
        limit() {
          return query;
        },
        async maybeSingle() {
          let data = null;
          if (table === "creator_accounts") data = creator;
          if (table === "creator_onboarding_drafts") data = creatorDrafts[filters.profile_id] ?? null;
          if (table === "brand_onboarding_drafts") data = brandDrafts[filters.profile_id] ?? null;
          return { data, error: null };
        },
        async single() {
          return { data: profiles[filters.id] ?? null, error: null };
        },
        then(resolve, reject) {
          const activeMemberships = new Set(brandMemberships
            .filter((membership) => !membership.revoked_at)
            .map((membership) => membership.workspace_id));
          const allBrands = [
            ...brands.map((brand) => ({ ...brand, created_by_user_id: brand.created_by_user_id ?? userId })),
            ...memberBrands,
          ];
          const accessibleBrands = allBrands.filter((brand) =>
            brand.created_by_user_id === userId || activeMemberships.has(brand.id));
          const data = table === "profiles"
            ? (filters.id ?? []).map((id) => profiles[id]).filter(Boolean)
            : table === "brand_memberships" ? brandMemberships
              : table === "brand_workspaces"
                ? filters.created_by_user_id
                  ? accessibleBrands.filter((brand) => brand.created_by_user_id === filters.created_by_user_id)
                  : accessibleBrands
                : [];
          return Promise.resolve({ data, error: null }).then(resolve, reject);
        },
      };
      return query;
    },
  };
  return { client, calls };
}

test("signed-out users cannot resolve onboarding state", async () => {
  const { client, calls } = fakeClient({ userId: null });
  await assert.rejects(loadCreatorOnboardingResume(client), /Authentication is required/);
  assert.equal(calls.length, 0);
});

test("Staff identity lookup stays off unless the migration-backed switch is enabled", async () => {
  const original = process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH;
  delete process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH;
  try {
    const disabled = fakeClient({ staffAccount: true });
    assert.equal((await loadAccountSignupIdentities(disabled.client)).role, "unassigned");
    assert.equal(disabled.calls.some(({ rpc }) => rpc === "has_current_staff_account"), false);

    process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH = "true";
    const enabled = fakeClient({ staffAccount: true });
    assert.equal((await loadAccountSignupIdentities(enabled.client)).role, "staff");
    assert.equal(enabled.calls.some(({ rpc }) => rpc === "has_current_staff_account"), true);

    const conflict = fakeClient({
      creator: { profile_id: "creator-1", onboarding_state: "in_progress" },
      staffAccount: true,
    });
    assert.equal((await loadAccountSignupIdentities(conflict.client)).role, "conflict");

    const unavailable = fakeClient({ staffRpcError: new Error("RPC unavailable") });
    await assert.rejects(loadAccountSignupIdentities(unavailable.client), /RPC unavailable/);

    const regular = fakeClient();
    assert.equal((await loadAccountSignupIdentities(regular.client)).role, "unassigned");
  } finally {
    if (original === undefined) delete process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH;
    else process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH = original;
  }
});

test("Brand membership history prevents a second Creator role, including revoked memberships", async () => {
  const { client } = fakeClient({
    creator: { profile_id: "creator-1", onboarding_state: "in_progress" },
    memberBrands: [{
      id: "workspace-1",
      profile_id: "brand-1",
      created_by_user_id: "brand-owner-1",
    }],
    brandMemberships: [{ workspace_id: "workspace-1", revoked_at: "2026-09-26T12:00:00Z" }],
  });
  const identities = await loadAccountSignupIdentities(client);
  assert.equal(identities.role, "conflict");
  assert.equal(identities.brands.length, 0);
  assert.deepEqual(await loadCreatorOnboardingResume(client), {
    kind: "identity_required", role: "creator",
  });
});

test("a Brand membership without an accessible workspace remains a Brand assignment", async () => {
  const { client } = fakeClient({
    brandMemberships: [{ workspace_id: "workspace-1", revoked_at: null }],
  });
  const identities = await loadAccountSignupIdentities(client);
  assert.equal(identities.role, "brand");
  assert.deepEqual(await loadBrandOnboardingResume(client), {
    kind: "identity_required", role: "brand",
  });
});

test("a revoked Brand membership cannot resume a teammate workspace", async () => {
  const { client } = fakeClient({
    userId: "brand-member-1",
    memberBrands: [{
      id: "workspace-owned-by-teammate",
      profile_id: "brand-1",
      created_by_user_id: "brand-owner-1",
    }],
    brandMemberships: [{
      workspace_id: "workspace-owned-by-teammate",
      revoked_at: "2026-09-26T12:00:00Z",
    }],
  });

  const identities = await loadAccountSignupIdentities(client);
  assert.equal(identities.role, "brand");
  assert.equal(identities.brands.length, 0);
  assert.deepEqual(await loadBrandOnboardingResume(client), {
    kind: "identity_required", role: "brand",
  });
});

test("an active Brand team member resumes a workspace created by another user", async () => {
  const { client } = fakeClient({
    userId: "brand-member-1",
    memberBrands: [{
      id: "workspace-owned-by-teammate",
      profile_id: "brand-1",
      created_by_user_id: "brand-owner-1",
    }],
    brandMemberships: [{ workspace_id: "workspace-owned-by-teammate", revoked_at: null }],
    profiles: {
      "brand-1": {
        id: "brand-1",
        published_at: "2026-09-26T12:00:00Z",
        display_name: "Lumen Skin",
        handle: "lumen_skin",
      },
    },
  });

  assert.deepEqual(await loadBrandOnboardingResume(client), {
    kind: "brand_ready",
    workspaceId: "workspace-owned-by-teammate",
    profileId: "brand-1",
    brandName: "Lumen Skin",
  });
});

test("creator resumes the saved server draft and exact screen", async () => {
  const draft = { profile_id: "creator-1", current_screen: "CON-ONB-003", revision: 4, niches: ["beauty"] };
  const { client } = fakeClient({
    creator: { profile_id: "creator-1", onboarding_state: "in_progress" },
    profiles: { "creator-1": { id: "creator-1", published_at: null, display_name: "Creator One", handle: "creator_one" } },
    creatorDrafts: { "creator-1": draft },
  });
  assert.deepEqual(await loadCreatorOnboardingResume(client), {
    kind: "creator_draft", profileId: "creator-1", displayName: "Creator One", handle: "creator_one", screen: "CON-ONB-003", draft,
  });
});

test("creator saved at review resumes at the final review screen", async () => {
  const draft = { profile_id: "creator-1", current_screen: "CON-ONB-005", revision: 7 };
  const { client } = fakeClient({
    creator: { profile_id: "creator-1", onboarding_state: "in_progress" },
    profiles: { "creator-1": { id: "creator-1", published_at: null, display_name: "Creator One", handle: "creator_one" } },
    creatorDrafts: { "creator-1": draft },
  });
  assert.deepEqual(await loadCreatorOnboardingResume(client), {
    kind: "creator_draft", profileId: "creator-1", displayName: "Creator One", handle: "creator_one", screen: "CON-ONB-005", draft,
  });
});

test("creator without an identity starts the creator flow", async () => {
  const { client } = fakeClient();
  assert.deepEqual(await loadCreatorOnboardingResume(client), {
    kind: "identity_required", role: "creator",
  });
});

test("completed creator must also have a published profile", async () => {
  const { client } = fakeClient({
    creator: { profile_id: "creator-1", onboarding_state: "complete" },
    profiles: { "creator-1": { id: "creator-1", published_at: null } },
  });
  await assert.rejects(loadCreatorOnboardingResume(client), /reconciliation/);
});

test("multiple brand workspaces require an explicit choice before loading a profile", async () => {
  const brands = [
    { id: "workspace-1", profile_id: "brand-1" },
    { id: "workspace-2", profile_id: "brand-2" },
  ];
  const { client, calls } = fakeClient({
    brands,
    profiles: {
      "brand-1": { id: "brand-1", display_name: "Lumen Skin", handle: "lumen_skin" },
      "brand-2": { id: "brand-2", display_name: "North Studio", handle: "north_studio" },
    },
  });
  assert.deepEqual(await loadBrandOnboardingResume(client), {
    kind: "choose_brand_workspace",
    workspaces: [
      { workspaceId: "workspace-1", profileId: "brand-1", brandName: "Lumen Skin", handle: "lumen_skin" },
      { workspaceId: "workspace-2", profileId: "brand-2", brandName: "North Studio", handle: "north_studio" },
    ],
  });
  assert.equal(calls.some(({ table }) => table === "profiles"), true);
  const profileReads = calls.filter(({ table }) => table === "profiles").length;
  await assert.rejects(loadBrandOnboardingResume(client, "foreign-workspace"), /unavailable/);
  assert.equal(calls.filter(({ table }) => table === "profiles").length, profileReads);
});

test("brand resumes its own saved draft or opens its completed workspace", async () => {
  const brands = [{ id: "workspace-1", profile_id: "brand-1" }];
  const draft = { profile_id: "brand-1", current_screen: "BR-ONB-002", revision: 3 };
  const incomplete = fakeClient({
    brands,
    profiles: { "brand-1": { id: "brand-1", published_at: null, display_name: "Lumen Skin", handle: "lumen_skin" } },
    brandDrafts: { "brand-1": draft },
  });
  assert.deepEqual(await loadBrandOnboardingResume(incomplete.client), {
    kind: "brand_draft", workspaceId: "workspace-1", profileId: "brand-1", brandName: "Lumen Skin", handle: "lumen_skin",
    screen: "BR-ONB-002", draft,
  });

  const complete = fakeClient({
    brands,
    profiles: { "brand-1": { id: "brand-1", published_at: "2026-09-25T00:00:00Z", display_name: "Lumen Skin" } },
  });
  assert.deepEqual(await loadBrandOnboardingResume(complete.client), {
    kind: "brand_ready", workspaceId: "workspace-1", profileId: "brand-1", brandName: "Lumen Skin",
  });
  assert.equal(complete.calls.some(({ table }) => table === "brand_onboarding_drafts"), false);
});

test("brand saved at review resumes at the final review screen", async () => {
  const draft = { profile_id: "brand-1", current_screen: "BR-ONB-003", revision: 8 };
  const { client } = fakeClient({
    brands: [{ id: "workspace-1", profile_id: "brand-1" }],
    profiles: { "brand-1": { id: "brand-1", published_at: null, display_name: "Lumen Skin", handle: "lumen_skin" } },
    brandDrafts: { "brand-1": draft },
  });
  assert.deepEqual(await loadBrandOnboardingResume(client), {
    kind: "brand_draft", workspaceId: "workspace-1", profileId: "brand-1", brandName: "Lumen Skin", handle: "lumen_skin",
    screen: "BR-ONB-003", draft,
  });
});
