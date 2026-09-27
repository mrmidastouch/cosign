import assert from "node:assert/strict";
import test from "node:test";
import { loadBrandCreatorPreview } from "../src/lib/supabase/brand-creator-discovery.ts";

const workspaceId = "20000000-0000-0000-0000-000000000001";
const profileId = "19000000-0000-0000-0000-000000000090";
const portrait = `public-profile-media/${profileId}/aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.jpg`;
const creator = {
  creator_profile_id: profileId,
  creator_handle: "alexcreates",
  creator_display_name: "Alex",
  creator_avatar_path: portrait,
  creator_bio: null,
  creator_experience: "Experienced",
  creator_campaign_types: ["ugc"],
  creator_niches: ["Home"],
  creator_signature: ["Storytelling"],
  published_at: "2026-09-25T12:00:00Z",
};

test("Brand Desk preview reads published Creators in its workspace and keeps rows when portrait signing fails", async () => {
  let request;
  const client = {
    rpc: async (name, args) => {
      request = { name, args };
      return { data: [creator], error: null };
    },
    storage: { from: () => ({
      createSignedUrl: async () => ({ data: null, error: new Error("temporary storage failure") }),
    }) },
  };
  const result = await loadBrandCreatorPreview(client, workspaceId);
  assert.equal(request.name, "list_brand_discoverable_creators");
  assert.equal(request.args.p_workspace_id, workspaceId);
  assert.equal(request.args.p_limit, 5);
  assert.deepEqual(result.creators, [creator]);
  assert.deepEqual(result.portraits, {});
  assert.equal(result.loadFailed, false);
});

test("Brand Desk preview distinguishes no published Creators from a failed member-scoped read", async () => {
  const client = { rpc: async () => ({ data: [], error: null }) };
  assert.deepEqual(await loadBrandCreatorPreview(client, workspaceId), {
    creators: [], portraits: {}, loadFailed: false,
  });
  client.rpc = async () => ({ data: null, error: new Error("membership unavailable") });
  assert.deepEqual(await loadBrandCreatorPreview(client, workspaceId), {
    creators: [], portraits: {}, loadFailed: true,
  });
});
