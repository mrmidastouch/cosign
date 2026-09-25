import assert from "node:assert/strict";
import test from "node:test";
import { CampaignRoomSendSession } from "../src/lib/campaign-room-send-session.ts";
import {
  listCampaignRoomPage, loadBrandCampaignRoomContext,
  loadCampaignRoomContext, loadCreatorRoomDeal, sendCampaignRoomMessage,
} from "../src/lib/supabase/campaign-room.ts";

const workspaceId = "11111111-1111-4111-8111-111111111111";
const campaignId = "22222222-2222-4222-8222-222222222222";
const otherId = "33333333-3333-4333-8333-333333333333";
const messageId = "44444444-4444-4444-8444-444444444444";
const secondId = "55555555-5555-4555-8555-555555555555";
const sentAt = "2026-09-25T12:00:00Z";
const userId = "66666666-6666-4666-8666-666666666666";
const dealId = "77777777-7777-4777-8777-777777777777";
const row = {
  message_id: messageId, body: "A real update", sent_at: sentAt,
  sender_role: "brand", sent_by_me: true,
};

test("Brand room context stays in the workspace and uses the published brief", async () => {
  const calls = [];
  const client = { from: (table) => {
    calls.push(table);
    if (table === "campaigns") return { select: () => ({
      eq: (field, id) => {
        assert.deepEqual([field, id], ["id", campaignId]);
        return { single: async () => ({ data: {
          id: campaignId, brand_workspace_id: workspaceId,
          kind: "ugc", state: "archived", published_version: 2, latest_version: 3,
        }, error: null }) };
      },
    }) };
    assert.equal(table, "campaign_versions");
    return { select: () => ({
      eq: (field, id) => {
        assert.deepEqual([field, id], ["campaign_id", campaignId]);
        return { eq: (versionField, version) => {
          assert.deepEqual([versionField, version], ["version", 2]);
          return { single: async () => ({ data: {
            title: "Pinned launch", brief: "Approved",
            requirements: null, deliverables_summary: "One clip",
            rights_summary: null, account_requirements: null, due_at: null,
          }, error: null }) };
        } };
      },
    }) };
  } };
  assert.deepEqual(await loadBrandCampaignRoomContext(
    client, workspaceId, campaignId,
  ), {
    campaignId, campaignType: "ugc", title: "Pinned launch",
    brief: "Approved", requirements: null, deliverablesSummary: "One clip",
    rightsSummary: null, accountRequirements: null, dueAt: null, archived: true,
  });
  assert.deepEqual(calls, ["campaigns", "campaign_versions"]);
  await assert.rejects(loadBrandCampaignRoomContext(
    client, otherId, campaignId,
  ), /unavailable/);
  assert.deepEqual(calls, ["campaigns", "campaign_versions", "campaigns"]);
});

test("member-checked room context confirms the pinned brief response", async () => {
  const client = { rpc: async (name, args) => {
    assert.deepEqual([name, args], ["get_campaign_room_context",
      { p_campaign_id: campaignId }]);
    return { data: [{
      campaign_id: campaignId, campaign_type: "ugc",
      title: "Pinned brief", brief: "Approved", requirements: null,
      deliverables_summary: "One clip", rights_summary: null,
      account_requirements: null, due_at: null, archived: true,
    }], error: null };
  } };
  assert.deepEqual(await loadCampaignRoomContext(client, campaignId), {
    campaignId, campaignType: "ugc", title: "Pinned brief",
    brief: "Approved", requirements: null, deliverablesSummary: "One clip",
    rightsSummary: null, accountRequirements: null, dueAt: null, archived: true,
  });
  const wrong = { rpc: async () => ({ data: [{
    campaign_id: otherId, campaign_type: "ugc", archived: false,
  }], error: null }) };
  await assert.rejects(loadCampaignRoomContext(wrong, campaignId), /not confirmed/);
});

test("Creator room deal read requires the signed-in deal owner", async () => {
  const client = { from: (table) => {
    assert.equal(table, "deals");
    return { select: (columns) => {
      assert.equal(columns, "campaign_id,creator_user_id,stage");
      return { eq: (field, value) => {
        assert.deepEqual([field, value], ["id", dealId]);
        return { single: async () => ({ data: {
          campaign_id: campaignId, creator_user_id: userId,
          stage: "contract_pending",
        }, error: null }) };
      } };
    } };
  } };
  assert.deepEqual(await loadCreatorRoomDeal(client, dealId, userId), {
    campaignId, stage: "contract_pending",
  });
  await assert.rejects(loadCreatorRoomDeal(client, dealId, otherId), /unavailable/);
});

test("room page pins channel and cursor, and rejects malformed rows", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: [row, { ...row, message_id: secondId }], error: null };
  } };
  const page = await listCampaignRoomPage(client, campaignId, "announcement", { limit: 1 });
  assert.deepEqual(page.messages, [row]);
  assert.deepEqual(page.nextCursor, { sentAt, messageId });
  assert.deepEqual(calls[0], {
    name: "list_campaign_room_messages",
    args: { p_campaign_id: campaignId, p_channel: "announcement",
      p_before_at: null, p_before_id: null, p_limit: 2 },
  });
  await listCampaignRoomPage(client, campaignId, "main", { before: page.nextCursor });
  assert.deepEqual(calls[1].args, {
    p_campaign_id: campaignId, p_channel: "main",
    p_before_at: sentAt, p_before_id: messageId, p_limit: 21,
  });
  await assert.rejects(listCampaignRoomPage(client, "bad", "main"), /Invalid/);
  await assert.rejects(listCampaignRoomPage(client, campaignId, "wrong"), /Invalid/);
  assert.equal(calls.length, 2);
  const malformed = { rpc: async () => ({ data: [{ ...row, sent_by_me: "yes" }], error: null }) };
  await assert.rejects(listCampaignRoomPage(malformed, campaignId, "main"), /not confirmed/);
});

test("room send requires server confirmation for the exact message ID and channel", async () => {
  const calls = [];
  const client = { rpc: async (name, args) => {
    calls.push({ name, args });
    return { data: messageId, error: null };
  } };
  assert.equal(await sendCampaignRoomMessage(client, {
    campaignId, messageId, channel: "announcement", body: "A real update",
  }), messageId);
  assert.deepEqual(calls[0], { name: "send_campaign_room_message", args: {
    p_campaign_id: campaignId, p_message_id: messageId,
    p_channel: "announcement", p_body: "A real update",
  } });
  await assert.rejects(sendCampaignRoomMessage(client, {
    campaignId, messageId, channel: "announcement", body: " padded ",
  }), /Invalid/);
  assert.equal(calls.length, 1);
  const wrong = { rpc: async () => ({ data: secondId, error: null }) };
  await assert.rejects(sendCampaignRoomMessage(wrong, {
    campaignId, messageId, channel: "main", body: "A real update",
  }), /not confirmed/);
});

test("uncertain room send retains channel, body, and ID across exact retry", async () => {
  const sends = [];
  const saved = [];
  let fail = true;
  const session = new CampaignRoomSendSession(
    async (attempt) => {
      sends.push({ ...attempt });
      if (fail) throw new Error("response lost");
      return attempt.messageId;
    },
    async () => [],
    () => messageId,
    (attempt) => saved.push(attempt && { ...attempt }),
  );
  await assert.rejects(session.sendNew(campaignId, "announcement", "A real update"),
    /response lost/);
  assert.deepEqual(session.pendingAttempt, {
    campaignId, messageId, channel: "announcement", body: "A real update",
  });
  await assert.rejects(session.sendNew(campaignId, "main", "Another message"),
    /Resolve the previous/);
  fail = false;
  assert.equal(await session.retryPending(), messageId);
  assert.deepEqual(sends, [sends[0], sends[0]]);
  assert.deepEqual(saved.at(-1), null);
  assert.equal(session.pendingAttempt, null);
});

test("restored room attempt reconciles an already saved message", async () => {
  let sends = 0;
  const session = new CampaignRoomSendSession(
    async () => { sends++; return messageId; },
    async (_, channel) => {
      assert.equal(channel, "main");
      return [row];
    },
  );
  session.restorePending({ campaignId, messageId, channel: "main", body: row.body });
  assert.equal(await session.retryPending(), messageId);
  assert.equal(sends, 0);
  assert.equal(session.pendingAttempt, null);
});
