import test from "node:test";
import assert from "node:assert/strict";
import {
  ProfileEditorError,
  loadMyBrandProfileForEdit,
  loadMyCreatorProfileForEdit,
  readConfirmedProfile,
  saveMyBrandProfile,
  saveMyCreatorProfile,
} from "../src/lib/supabase/profile-editor.ts";
import { profileEditorRetryPath } from "../src/lib/profile-editor-route.ts";

const creatorId = "21000000-0000-0000-0000-000000000001";
const brandId = "21000000-0000-0000-0000-000000000002";
const requestId = "30000000-0000-0000-0000-000000000001";

test("profile save confirmation uses the current profile and declines stale or failed reads", async () => {
  const saved = { profile_revision: 4, handle: "saved" };
  const superseding = { profile_revision: 5, handle: "newer" };
  assert.equal(await readConfirmedProfile(async () => saved, 4), saved);
  assert.equal(await readConfirmedProfile(async () => superseding, 4), superseding);
  assert.equal(await readConfirmedProfile(async () => saved, 5), null);
  assert.equal(await readConfirmedProfile(async () => { throw new Error("read failed"); }, 4), null);
});

test("profile retry returns to the same Brand workspace after a failed read", () => {
  assert.equal(profileEditorRetryPath("brand", brandId),
    `/app/brand/profile/edit?workspace=${brandId}`);
  assert.equal(profileEditorRetryPath("brand"), "/app/brand/profile/edit");
  assert.equal(profileEditorRetryPath("creator"), "/app/creator/profile/edit");
});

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

test("Creator profile save sends the same request id and expected revision to the owner RPC", async () => {
  const client = fakeClient({ data: 4, error: null });
  const revision = await saveMyCreatorProfile(client, {
    profile_id: creatorId,
    expectedRevision: 3,
    requestId,
    handle: "creator",
    display_name: "Creator Name",
    avatar_path: null,
    bio: null,
    experience: "Experienced",
    campaign_types: ["ugc"],
    niches: ["beauty"],
    creative_signature: ["warm", "honest", "bold"],
    work_example_urls: [
      "https://example.com/one", "https://example.com/two", "https://example.com/three",
    ],
  });

  assert.equal(revision, 4);
  assert.deepEqual(client.calls, [{
    name: "update_my_creator_profile_web",
    args: {
      p_profile_id: creatorId,
      p_expected_revision: 3,
      p_request_id: requestId,
      p_handle: "creator",
      p_display_name: "Creator Name",
      p_avatar_path: null,
      p_bio: null,
      p_experience: "Experienced",
      p_campaign_types: ["ugc"],
      p_niches: ["beauty"],
      p_creative_signature: ["warm", "honest", "bold"],
      p_work_example_urls: [
        "https://example.com/one", "https://example.com/two", "https://example.com/three",
      ],
    },
  }]);
});

test("Brand profile load rejects rows outside the expected profile", async () => {
  const client = fakeClient({ data: [{
    profile_id: brandId,
    profile_revision: 1,
    handle: "brand",
    display_name: "Brand Name",
    avatar_path: "brand-public-media/image.png",
    bio: null,
    contact_email: "team@example.com",
    work_email_verified: true,
    website: null,
    years_in_business: 0,
    industry: "Beauty",
    about: null,
    campaign_types: ["ugc"],
    partnership_goal: null,
  }], error: null });

  await assert.rejects(loadMyBrandProfileForEdit(client, creatorId), (error) =>
    error instanceof ProfileEditorError && error.operation === "unavailable");
});

test("Creator profile load returns a single valid owner row", async () => {
  const row = {
    profile_id: creatorId,
    profile_revision: 2,
    handle: "creator",
    display_name: "Creator Name",
    avatar_path: null,
    bio: null,
    experience: "Experienced",
    campaign_types: ["ugc"],
    niches: ["beauty"],
    creative_signature: ["warm", "honest", "bold"],
    work_example_urls: [
      "https://example.com/one", "https://example.com/two", "https://example.com/three",
    ],
  };
  const profile = await loadMyCreatorProfileForEdit(fakeClient({ data: [row], error: null }), creatorId);
  assert.deepEqual(profile, row);
});

test("stale revision errors are exposed as a profile conflict", async () => {
  const attempt = {
    profile_id: creatorId,
    expectedRevision: 2,
    requestId,
    handle: "brand",
    display_name: "Brand Name",
    avatar_path: "brand-public-media/image.png",
    website: null,
    years_in_business: 0,
    industry: "Beauty",
    about: null,
    campaign_types: ["ugc"],
    partnership_goal: null,
  };
  for (const error of [{ code: "40001" }, { code: "P0001", message: "profile_changed" }]) {
    await assert.rejects(saveMyBrandProfile(fakeClient({ data: null, error }), attempt),
      (cause) => cause instanceof ProfileEditorError && cause.operation === "conflict");
  }
  await assert.rejects(saveMyBrandProfile(fakeClient({ data: null, error: { code: "P0001", message: "other" } }), attempt),
    (cause) => cause instanceof ProfileEditorError && cause.operation === "retryable");
});

test("a missing web wrapper never falls back to the retrying legacy profile RPC", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return name.endsWith("_web") ? { data: null, error: { code: "PGRST202" } } : { data: 3, error: null };
  } };
  const attempt = { profile_id: brandId, expectedRevision: 2, requestId, handle: "brand", display_name: "Brand",
    avatar_path: "", website: null, years_in_business: 0, industry: "Beauty", about: null, campaign_types: ["ugc"], partnership_goal: null };
  await assert.rejects(saveMyBrandProfile(client, attempt), (cause) =>
    cause instanceof ProfileEditorError && cause.operation === "retryable");
  assert.deepEqual(calls.map(({ name }) => name), ["update_my_brand_profile_web"]);
  calls.length = 0;
  const creatorAttempt = { profile_id: creatorId, expectedRevision: 2, requestId, handle: "creator",
    display_name: "Creator", avatar_path: null, bio: null, experience: "Experienced", campaign_types: ["ugc"],
    niches: ["beauty"], creative_signature: ["warm", "honest", "bold"],
    work_example_urls: ["https://example.com/one", "https://example.com/two", "https://example.com/three"] };
  await assert.rejects(saveMyCreatorProfile(client, creatorAttempt), (cause) =>
    cause instanceof ProfileEditorError && cause.operation === "retryable");
  assert.deepEqual(calls.map(({ name }) => name), ["update_my_creator_profile_web"]);
});

test("a database handle collision is exposed as an unavailable handle", async () => {
  for (const role of ["creator", "brand"]) {
    const client = fakeClient({ data: null, error: { code: "23505" } });
    const save = role === "creator" ? saveMyCreatorProfile : saveMyBrandProfile;
    const profile = role === "creator" ? {
      profile_id: creatorId,
      expectedRevision: 1,
      requestId,
      handle: "taken",
      display_name: "Creator Name",
      avatar_path: null,
      bio: null,
      experience: "Experienced",
      campaign_types: ["ugc"],
      niches: ["beauty"],
      creative_signature: ["warm", "honest", "bold"],
      work_example_urls: [
        "https://example.com/one", "https://example.com/two", "https://example.com/three",
      ],
    } : {
      profile_id: brandId,
      expectedRevision: 1,
      requestId,
      handle: "taken",
      display_name: "Brand Name",
      avatar_path: null,
      website: null,
      years_in_business: 1,
      industry: "Beauty",
      about: null,
      campaign_types: ["ugc"],
      partnership_goal: null,
    };

    await assert.rejects(save(client, profile), (error) =>
      error instanceof ProfileEditorError
        && error.operation === "handle-unavailable"
        && error.message === "That handle is unavailable. Choose another.");
  }
});
