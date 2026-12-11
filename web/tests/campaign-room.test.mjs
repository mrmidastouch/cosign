import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { withBoardReadTimeout } from "../src/lib/creator-board-read-timeout.ts";
import { CampaignRoomSendSession } from "../src/lib/campaign-room-send-session.ts";
import { subscribeToCampaignRoomMessageChanges } from "../src/lib/supabase/message-invalidations.ts";
import {
  listBrandCampaignRoomLinks, listCampaignRoomPage, loadBrandCampaignRoomContext,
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

test("stalled room sends and history reads release the exact message for retry", async () => {
  let finishFirst;
  const attempts = [];
  const session = new CampaignRoomSendSession((attempt) => {
    attempts.push(attempt.messageId);
    return withBoardReadTimeout(attempts.length === 1
      ? new Promise((resolve) => { finishFirst = resolve; })
      : Promise.resolve(attempt.messageId), 10);
  }, () => withBoardReadTimeout(new Promise(() => {}), 10), () => messageId);
  await assert.rejects(session.sendNew(campaignId, "main", "Hello"), /timeout/);
  assert.equal(await session.retryPending(), messageId);
  assert.deepEqual(attempts, [messageId, messageId]);
  finishFirst(messageId);
  await new Promise((resolve) => setTimeout(resolve, 0));
  assert.equal(session.pendingAttempt, null);
});

test("a denied room history check never retries the pinned send", async () => {
  for (const code of ["42501", "28000"]) {
    let sends = 0;
    const session = new CampaignRoomSendSession(async () => {
      sends++;
      throw new Error("response lost");
    }, async () => { throw { code }; }, () => messageId);
    await assert.rejects(session.sendNew(campaignId, "main", "Hello"), /response lost/);
    await assert.rejects(session.retryPending(), { code });
    assert.equal(sends, 1);
    assert.equal(session.pendingAttempt.messageId, messageId);
  }
});

test("room message limit counts Unicode code points", async () => {
  const body = "😀".repeat(4000);
  const client = {rpc: async (_name, args) => { assert.equal(args.p_body, body); return {data: messageId, error: null}; }};
  assert.equal(await sendCampaignRoomMessage(client, {campaignId, messageId, channel: "main", body}), messageId);
  await assert.rejects(sendCampaignRoomMessage(client, {campaignId, messageId, channel: "main", body: body + "😀"}), /Invalid/);
});

test("the Brand room directory uses the limited scoped result and retains its exact cursor", async () => {
  const updated_at = "2026-11-25T11:00:00.123456+00:00";
  const rooms = Array.from({ length: 21 }, (_, index) => ({
    campaign_id: `22222222-2222-4222-8222-${String(index).padStart(12, "0")}`,
    campaign_type: "ugc", title: "Room " + index, updated_at,
  }));
  const client = { rpc: async (name, args) => {
    assert.equal(name, "list_brand_campaign_room_links");
    assert.deepEqual(args, {
      p_workspace_id: workspaceId, p_before_at: null, p_before_id: null, p_limit: 21,
    });
    return { data: rooms, error: null };
  } };
  assert.deepEqual(await listBrandCampaignRoomLinks(client, workspaceId), {
    rooms: rooms.slice(0, 20), nextCursor: { updatedAt: updated_at, campaignId: rooms[19].campaign_id },
  });
});

test("an older server checks every candidate’s room before showing the link", async () => {
  const calls = [];
  const candidates = [campaignId, otherId].map((campaign_id) => ({
    campaign_id, campaign_type: "ugc", title: "Candidate", updated_at: sentAt,
    latest_version: 1, applicant_count: 0, pending_review_count: 0,
  }));
  const client = { rpc: async (name, args) => {
    calls.push([name, args]);
    if (name === "list_brand_campaign_room_links") return { error: { code: "PGRST202" } };
    if (name === "list_brand_campaign_summaries") return { data: candidates, error: null };
    assert.equal(name, "list_campaign_room_messages");
    return args.p_campaign_id === otherId
      ? { error: { code: "42501" } }
      : { data: [], error: null };
  } };
  assert.deepEqual(await listBrandCampaignRoomLinks(client, workspaceId), {
    rooms: [{ campaign_id: campaignId, campaign_type: "ugc", title: "Candidate", updated_at: sentAt }],
    nextCursor: null,
  });
  assert.deepEqual(calls.slice(2).map(([, args]) => [args.p_campaign_id, args.p_channel]),
    [[campaignId, "main"], [otherId, "main"]]);
});

const row = {
  message_id: messageId, body: "A real update", sent_at: sentAt,
  sender_role: "brand", sent_by_me: true,
};

test("campaign-room entry opens Main chat with its composer visible", () => {
  const source = readFileSync(new URL(
    "../src/components/campaign-room.tsx", import.meta.url,
  ), "utf8");
  assert.match(source, /const \[tab, setTab\] = useState<Tab>\("main"\)/);
  assert.match(source, /const currentTab = useRef<Tab>\("main"\)/);
  assert.match(source, /currentTab\.current = "main";\s*setTab\("main"\)/,
    "a room change must also land on Main chat");
  assert.match(source, /\{\(tab !== "brief" \|\| pending\) && !\(tab === "announcement" && !canAnnounce\) && <div className="deal-chat__bottom">[\s\S]*?<form aria-busy=\{busy\}/,
    "the default Main chat tab renders the composer while unauthorized announcements stay read-only");
  assert.match(source,
    /subscribeToCampaignRoomMessageChanges\([\s\S]*?refreshVisibleChannel, refreshVisibleChannel, refreshVisibleChannel,/,
    "message changes, reconnects, and channel failures all trigger a room refresh");
  assert.match(source,
    /useEffect\(\(\) => \{\s*setBody\(readRoomDraft\("main"\)\);\s*try \{[\s\S]*?session\.restorePending\(attempt\)/,
    "a room reopened on Main chat restores its draft while checking any separate send attempt");
});

test("campaign-room realtime recovery refreshes on message, reconnect, and disconnect", () => {
  const callbacks = {};
  let removed = null;
  const channel = {
    on(kind, filter, callback) {
      assert.equal(kind, "broadcast");
      assert.deepEqual(filter, { event: "campaign_room_messages_changed" });
      callbacks.message = callback;
      return this;
    },
    subscribe(callback) {
      callbacks.status = callback;
      return this;
    },
  };
  const client = {
    channel(topic, config) {
      assert.equal(topic, `campaign:${campaignId}:channel:main:messages`);
      assert.deepEqual(config, { config: { private: true } });
      return channel;
    },
    removeChannel(value) { removed = value; },
  };
  let refreshCount = 0;
  let reconnectCount = 0;
  let unavailableCount = 0;
  const unsubscribe = subscribeToCampaignRoomMessageChanges(
    client, campaignId, "main", () => refreshCount++,
    () => reconnectCount++, () => unavailableCount++,
  );

  callbacks.message({ payload: "ignored" });
  callbacks.status("SUBSCRIBED");
  callbacks.status("CHANNEL_ERROR");
  callbacks.status("TIMED_OUT");
  callbacks.status("CLOSED");
  assert.equal(refreshCount, 1);
  assert.equal(reconnectCount, 1);
  assert.equal(unavailableCount, 3);

  unsubscribe();
  assert.equal(removed, channel);
});

test("campaign room composer sends on desktop Enter without breaking multiline input", () => {
  const source = readFileSync(new URL(
    "../src/components/campaign-room.tsx", import.meta.url,
  ), "utf8");
  const keyHandler = source.match(/onKeyDown=\{\(event\) => \{([\s\S]*?)\}\}\s*onChange=/)?.[1];
  assert.ok(keyHandler, "campaign room textarea has a keyboard send handler");
  assert.match(keyHandler, /event\.key !== "Enter" \|\| event\.shiftKey \|\| event\.repeat/);
  assert.match(keyHandler, /event\.nativeEvent\.isComposing/);
  assert.match(keyHandler, /window\.matchMedia\("\(pointer: coarse\)"\)\.matches/);
  assert.match(keyHandler, /!body\.trim\(\)/);
  assert.match(keyHandler, /event\.preventDefault\(\);\s*void submit\(tab, false\);/);
  assert.match(source, /Enter to send · Shift\+Enter for a new line/);
});

test("campaign room reserves a send synchronously to prevent duplicate-submit uncertainty", () => {
  const source = readFileSync(new URL(
    "../src/components/campaign-room.tsx", import.meta.url,
  ), "utf8");
  const send = source.match(/async function submit\(channel: CampaignRoomChannel, retry: boolean\) \{([\s\S]*?)\n  \}/)?.[1];
  assert.ok(send, "campaign room submit handler exists");
  const guardIndex = send.indexOf(
    "if (!ownerRead || !canApply(ownerRead) || busy || sendLockRef.current?.roomKey === submitRoomKey) return;",
  );
  const reserveIndex = send.indexOf(
    "sendLockRef.current = { roomKey: submitRoomKey, token: sendToken };",
  );
  const firstAwait = send.indexOf("await ");
  const busyIndex = send.indexOf("setBusy(true)");
  assert.ok(guardIndex >= 0, "a second submit for the same room is ignored synchronously");
  assert.ok(reserveIndex > guardIndex && reserveIndex < firstAwait,
    "the room lock is reserved before the first asynchronous operation");
  assert.ok(reserveIndex < busyIndex,
    "the lock does not depend on React committing its busy state");
  assert.match(send, /finally \{\s*if \(sendLockRef\.current\?\.token === sendToken\) sendLockRef\.current = null;\s*if \(canApply\(ownerRead\) && currentRoomKey\.current === submitRoomKey\) setBusy\(false\);/);
});

test("campaign room can send while history is unavailable and shows the local message", () => {
  const source = readFileSync(new URL(
    "../src/components/campaign-room.tsx", import.meta.url,
  ), "utf8");
  const keyHandler = source.match(/onKeyDown=\{\(event\) => \{([\s\S]*?)\}\}\s*onChange=/)?.[1];
  assert.ok(keyHandler, "campaign room textarea has a keyboard send handler");
  const send = source.match(/async function submit\(channel: CampaignRoomChannel, retry: boolean\) \{([\s\S]*?)\n  \}/)?.[1];
  assert.ok(send, "campaign room submit handler exists");
  assert.match(send, /if \(!ownerRead \|\| !canApply\(ownerRead\) \|\| busy \|\| sendLockRef\.current\?\.roomKey === submitRoomKey\) return/);
  assert.doesNotMatch(send, /loadState/);
  assert.match(keyHandler, /!body\.trim\(\)/);
  assert.doesNotMatch(keyHandler, /loadState/);
  assert.match(source, /disabled=\{busy \|\| !body\.trim\(\)\}/);
  assert.match(source, /<form aria-busy=\{busy\}/);
  assert.match(source, /loadState !== "ready" && visibleEcho && <ol[\s\S]*?deal-chat__message--local/);
  assert.match(source, /setBody\(value\);\s*saveRoomDraft\(tab, value\);/);
  assert.match(source, /Check and retry/);
});

test("campaign room mounts its private view and scoped operations only for the route owner", () => {
  const source = readFileSync(new URL("../src/components/campaign-room.tsx", import.meta.url), "utf8");
  const wrapper = source.split("export function CampaignRoomView")[1]?.split("function CampaignRoomSession")[0];
  assert.match(wrapper, /client\.auth\.onAuthStateChange/);
  assert.match(wrapper, /ownerFence\.current\.setOwner\(owner\)/);
  const fallback = wrapper.split("if (authOwner !== expectedOwner || accessDenied)")[1]?.split("return <CampaignRoomSession")[0];
  assert.match(fallback, /Sign in to view this campaign room/);
  assert.doesNotMatch(fallback, /context\.|\btextarea\b|deal-chat__messages/);
  assert.match(source, /runWithOwnerAccess\(client, userId, \(ownerClient\) => sendCampaignRoomMessage\(ownerClient, attempt\)\)/);
  assert.match(source, /runWithOwnerAccess\(client, userId,\s*\(ownerClient\) => listCampaignRoomPage\(ownerClient, context\.campaignId, channel/);
  assert.match(source, /!roomRevoked\.current && ownerFence\.isCurrent\(read, userId\)/);
  assert.match(source, /cause\.message === "announcement_permission_denied"\) return false/);
});

test("campaign room keeps channel drafts isolated and clears state when the room changes", () => {
  const source = readFileSync(new URL(
    "../src/components/campaign-room.tsx", import.meta.url,
  ), "utf8");
  assert.match(source, /setBody\(next === "brief" \? "" : readRoomDraft\(next\)\)/);
  assert.match(source, /campaignRoomDraftKey\(storageKey, channel\)/);
  assert.match(source, /onChange=\{\(event\) => \{[\s\S]*?saveRoomDraft\(tab, value\);[\s\S]*?\}\}/);
  const roomReset = source.match(/useEffect\(\(\) => \{\s*currentTab\.current = "main";\s*setTab\("main"\);([\s\S]*?)\}, \[context\.archived, roomKey, setEcho\]\);/)?.[1];
  assert.ok(roomReset, "room change reset effect exists");
  assert.match(roomReset, /setBody\(""\)/);
  assert.match(roomReset, /setPending\(false\)/);
  assert.match(roomReset, /setBusy\(false\)/);
});

test("Brand room context stays in the workspace and uses the published brief", async () => {
  const calls = [];
  const unavailable = { code: "42501", message: "campaign_room_unavailable" };
  let accessError = null;
  const client = { rpc: async (name, args) => {
    assert.equal(name, "list_campaign_room_messages");
    assert.equal(args.p_campaign_id, campaignId);
    assert.equal(args.p_channel, "main");
    assert.equal(args.p_limit, 2);
    calls.push("room authorization");
    return { data: [], error: accessError };
  }, from: (table) => {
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
  assert.deepEqual(calls, ["campaigns", "campaign_versions", "room authorization"]);
  await assert.rejects(loadBrandCampaignRoomContext(
    client, otherId, campaignId,
  ), /unavailable/);
  assert.deepEqual(calls, ["campaigns", "campaign_versions", "room authorization", "campaigns"]);
  accessError = unavailable;
  await assert.rejects(loadBrandCampaignRoomContext(client, workspaceId, campaignId),
    (cause) => cause === unavailable);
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
    const older = { ...row, message_id: secondId, sent_at: "2026-09-24T12:00:00Z" };
    return { data: args.p_before_id ? [older] : [row, older], error: null };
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
  const repeated = { rpc: async () => ({ data: [row], error: null }) };
  await assert.rejects(listCampaignRoomPage(repeated, campaignId, "main", { before: page.nextCursor }), /not confirmed/);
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

test("room retry uses the exact idempotent attempt when history is unavailable", async () => {
  const sends = [];
  let failFirstSend = true;
  const session = new CampaignRoomSendSession(
    async (attempt) => {
      sends.push({ ...attempt });
      if (failFirstSend) throw new Error("response lost");
      return attempt.messageId;
    },
    async () => { throw new Error("history unavailable"); },
    () => messageId,
  );
  await assert.rejects(session.sendNew(campaignId, "main", "A real update"), /response lost/);
  failFirstSend = false;

  assert.equal(await session.retryPending(), messageId);
  assert.deepEqual(sends, [
    { campaignId, messageId, channel: "main", body: "A real update" },
    { campaignId, messageId, channel: "main", body: "A real update" },
  ]);
  assert.equal(session.pendingAttempt, null);
});

test("room history confirms only the exact pending message for its campaign and channel", () => {
  const session = new CampaignRoomSendSession(async () => messageId, async () => []);
  const attempt = { campaignId, messageId, channel: "main", body: row.body };
  session.restorePending(attempt);
  assert.equal(session.confirmFromHistory(otherId, "main", [row]), false);
  assert.equal(session.confirmFromHistory(campaignId, "announcement", [row]), false);
  assert.equal(session.confirmFromHistory(campaignId, "main", [{
    ...row, body: "A different update",
  }]), false);
  assert.deepEqual(session.pendingAttempt, attempt);
  assert.equal(session.confirmFromHistory(campaignId, "main", [row]), true);
  assert.equal(session.pendingAttempt, null);
});
