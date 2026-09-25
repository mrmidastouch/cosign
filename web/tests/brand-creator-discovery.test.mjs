import assert from "node:assert/strict";
import test from "node:test";
import {
  listDiscoverableCreators, signedCreatorPortraitUrl,
} from "../src/lib/supabase/brand-creator-discovery.ts";

const workspaceId = "20000000-0000-0000-0000-000000000001";
const creator = (suffix) => ({
  creator_profile_id: `19000000-0000-0000-0000-0000000000${suffix}`,
  creator_handle: `creator_${suffix}`,
  creator_display_name: `Creator ${suffix}`,
  creator_avatar_path: null,
  creator_bio: null,
  creator_experience: "Experienced",
  creator_campaign_types: ["ugc"],
  creator_niches: ["home"],
  creator_signature: ["storytelling"],
  published_at: "2026-09-25T12:00:00Z",
});

test("Brand discovery uses scoped filters and a stable lookahead cursor", async () => {
  let request;
  const client = { rpc: async (name, args) => {
    request = { name, args };
    return { data: [creator("90"), creator("91"), creator("92")], error: null };
  } };
  const page = await listDiscoverableCreators(client, workspaceId, {
    search: "  Home  ", campaignType: "ugc", limit: 2,
  });
  assert.deepEqual(request, {
    name: "list_brand_discoverable_creators",
    args: {
      p_workspace_id: workspaceId, p_search: "Home",
      p_campaign_type: "ugc", p_before_at: null, p_before_id: null,
      p_limit: 3,
    },
  });
  assert.equal(page.creators.length, 2);
  assert.deepEqual(page.nextCursor, {
    publishedAt: "2026-09-25T12:00:00Z",
    profileId: creator("91").creator_profile_id,
  });
  client.rpc = async (_name, args) => {
    request = args;
    return { data: [creator("92")], error: null };
  };
  const next = await listDiscoverableCreators(client, workspaceId, {
    before: page.nextCursor, limit: 2,
  });
  assert.equal(request.p_before_id, creator("91").creator_profile_id);
  assert.equal(next.nextCursor, null);
});

test("Brand discovery rejects invalid inputs and unconfirmed responses", async () => {
  let called = false;
  const client = { rpc: async () => { called = true; return { data: [], error: null }; } };
  await assert.rejects(listDiscoverableCreators(client, "bad"), /Invalid/);
  await assert.rejects(listDiscoverableCreators(client, workspaceId, { limit: 50 }), /Invalid/);
  await assert.rejects(listDiscoverableCreators(client, workspaceId,
    { campaignType: "invalid" }), /Invalid/);
  await assert.rejects(listDiscoverableCreators(client, workspaceId,
    { before: { publishedAt: "yesterday", profileId: creator("90").creator_profile_id } }), /Invalid/);
  assert.equal(called, false);

  client.rpc = async () => ({ data: [{ ...creator("90"), published_at: "bad" }], error: null });
  await assert.rejects(listDiscoverableCreators(client, workspaceId), /not confirmed/);
  client.rpc = async () => ({ data: null, error: new Error("member revoked") });
  await assert.rejects(listDiscoverableCreators(client, workspaceId), /member revoked/);
});

test("Creator portrait signing accepts only that published profile's bucket path", async () => {
  let signed;
  const client = { storage: { from: (bucket) => ({
    createSignedUrl: async (path, seconds) => {
      signed = { bucket, path, seconds };
      return { data: { signedUrl: "https://example.test/photo" }, error: null };
    },
  }) } };
  const profile = creator("90");
  const image = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.jpg";
  profile.creator_avatar_path = `public-profile-media/${profile.creator_profile_id}/${image}`;
  assert.equal(await signedCreatorPortraitUrl(client, profile), "https://example.test/photo");
  assert.deepEqual(signed, {
    bucket: "public-profile-media", path: `${profile.creator_profile_id}/${image}`,
    seconds: 300,
  });
  profile.creator_avatar_path = `public-profile-media/${creator("91").creator_profile_id}/${image}`;
  assert.equal(await signedCreatorPortraitUrl(client, profile), null);
  profile.creator_avatar_path = "brand-public-media/unrelated.jpg";
  assert.equal(await signedCreatorPortraitUrl(client, profile), null);
});
