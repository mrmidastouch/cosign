import assert from "node:assert/strict";
import test from "node:test";
import {
  listActiveBrandInboxWorkspaces, listBrandPrivateInbox,
  loadBrandDealConversationContext,
} from "../src/lib/supabase/brand-private-inbox.ts";

const workspaceId = "11111111-1111-4111-8111-111111111111";
const dealId = "22222222-2222-4222-8222-222222222222";
const secondId = "33333333-3333-4333-8333-333333333333";
const profileId = "44444444-4444-4444-8444-444444444444";
const campaignId = "55555555-5555-4555-8555-555555555555";
const actorId = "66666666-6666-4666-8666-666666666666";
const activityAt = "2026-09-25T12:00:00Z";
const row = {
  deal_id: dealId, campaign_id: campaignId, campaign_version: 1,
  campaign_type: "tiktok_shop", campaign_title: "Real Shop",
  creator_profile_id: profileId, creator_handle: "creator_one",
  creator_display_name: "Creator One", deal_stage: "contract_pending",
  deal_origin: "campaign_application",
  accepted_at: "2026-09-25T11:00:00Z", activity_at: activityAt,
  last_message_at: activityAt, last_message_preview: "A real reply",
  last_message_sender_role: "brand",
};

test("Brand Inbox reader pins a capped activity cursor", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [row, { ...row, deal_id: secondId }], error: null };
  } };
  const page = await listBrandPrivateInbox(client, workspaceId, { limit: 1 });
  assert.deepEqual(page.conversations, [row]);
  assert.deepEqual(page.nextCursor, { activityAt, dealId });
  assert.deepEqual(calls[0], { name: "list_brand_private_inbox", args: {
    p_workspace_id: workspaceId, p_before_at: null,
    p_before_id: null, p_limit: 2,
  } });
  await listBrandPrivateInbox(client, workspaceId, { before: page.nextCursor });
  assert.deepEqual(calls[1].args, {
    p_workspace_id: workspaceId, p_before_at: activityAt,
    p_before_id: dealId, p_limit: 21,
  });
});

test("Brand Inbox reader rejects invalid page requests and malformed rows", async () => {
  let calls = 0;
  const client = { rpc: async () => {
    calls++;
    return { data: [{ ...row, last_message_sender_role: "staff" }], error: null };
  } };
  await assert.rejects(listBrandPrivateInbox(client, "bad"), /Invalid/);
  await assert.rejects(listBrandPrivateInbox(client, workspaceId, {
    limit: 50,
  }), /Invalid/);
  assert.equal(calls, 0);
  await assert.rejects(listBrandPrivateInbox(client, workspaceId), /not confirmed/);
  assert.equal(calls, 1);
});

test("Brand Inbox preserves the server-confirmed outreach origin", async () => {
  const client = { rpc: async () => ({
    data: [{ ...row, deal_origin: "brand_outreach" }], error: null,
  }) };
  const page = await listBrandPrivateInbox(client, workspaceId);
  assert.equal(page.conversations[0].deal_origin, "brand_outreach");
  await assert.rejects(listBrandPrivateInbox({ rpc: async () => ({
    data: [{ ...row, deal_origin: "unknown" }], error: null,
  }) }, workspaceId), /not confirmed/);
});

test("Brand Inbox workspace choices use only current membership and readable profiles", async () => {
  const calls = [];
  const client = { from: (table) => {
    calls.push(table);
    if (table === "brand_memberships") return {
      select: () => ({ eq: (column, id) => {
        assert.deepEqual([column, id], ["user_id", actorId]);
        return { is: async (field, value) => {
          assert.deepEqual([field, value], ["revoked_at", null]);
          return { data: [{ workspace_id: workspaceId }], error: null };
        } };
      } }),
    };
    if (table === "brand_workspaces") return {
      select: () => ({ in: async (field, ids) => {
        assert.deepEqual([field, ids], ["id", [workspaceId]]);
        return { data: [{ id: workspaceId, profile_id: profileId }], error: null };
      } }),
    };
    return {
      select: () => ({ in: async (field, ids) => {
        assert.deepEqual([field, ids], ["id", [profileId]]);
        return { data: [{ id: profileId, display_name: "Real Brand" }], error: null };
      } }),
    };
  } };
  assert.deepEqual(await listActiveBrandInboxWorkspaces(client, actorId), [
    { id: workspaceId, name: "Real Brand" },
  ]);
  assert.deepEqual(calls, ["brand_memberships", "brand_workspaces", "profiles"]);
});

test("conversation context rejects a deal from another workspace", async () => {
  const makeClient = (actualWorkspace) => ({
    rpc: async () => ({ data: [], error: null }),
    from: (table) => {
      assert.equal(table, "deals");
      return { select: () => ({ eq: () => ({ single: async () => ({
        data: {
          campaign_id: campaignId, campaign_version: 1,
          creator_profile_id: profileId,
          brand_workspace_id: actualWorkspace,
        }, error: null,
      }) }) }) };
    },
  });
  await assert.rejects(loadBrandDealConversationContext(
    makeClient(secondId), workspaceId, dealId,
  ), /unavailable/);

  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [], error: null };
  }, from: (table) => {
    if (table === "deals") return makeClient(workspaceId).from(table);
    if (table === "profiles") return { select: () => ({
      eq: () => ({ maybeSingle: async () => ({
        data: { display_name: "Creator One" }, error: null,
      }) }),
    }) };
    assert.equal(table, "campaign_versions");
    return { select: () => ({ eq: () => ({
      eq: () => ({ single: async () => ({
        data: { title: "Real Shop" }, error: null,
      }) }),
    }) }) };
  } };
  assert.deepEqual(await loadBrandDealConversationContext(
    client, workspaceId, dealId,
  ), { campaignId, creatorName: "Creator One", campaignTitle: "Real Shop" });
  assert.deepEqual(calls, [{ name: "list_deal_private_messages", args: {
    p_deal_id: dealId, p_limit: 1,
  } }]);
});

test("private conversation entry fails closed when the membership RPC denies access", async () => {
  const tables = [];
  const client = {
    rpc: async (name) => {
      assert.equal(name, "list_deal_private_messages");
      return { data: null, error: { code: "42501" } };
    },
    from: (table) => {
      tables.push(table);
      if (table === "deals") return {
        select: () => ({ eq: () => ({ single: async () => ({ data: {
          campaign_id: campaignId, campaign_version: 1,
          creator_profile_id: profileId, brand_workspace_id: workspaceId,
        }, error: null }) }) }),
      };
      throw new Error("Context must not load after membership denial.");
    },
  };
  await assert.rejects(loadBrandDealConversationContext(client, workspaceId, dealId),
    (error) => error.code === "42501");
  assert.deepEqual(tables, ["deals"]);
});
