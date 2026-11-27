import assert from "node:assert/strict";
import test from "node:test";
import {
  subscribeToCampaignRoomMessageChanges,
  subscribeToDealMessageChanges,
} from "../src/lib/supabase/message-invalidations.ts";

const dealId = "11111111-1111-4111-8111-111111111111";
const campaignId = "22222222-2222-4222-8222-222222222222";

function realtimeClient() {
  const calls = [];
  const channel = {
    on: (...args) => { calls.push(["on", ...args]); return channel; },
    subscribe: (handler) => { calls.push(["subscribe", handler]); return channel; },
  };
  return {
    calls,
    channel: (topic, config) => { calls.push(["channel", topic, config]); return channel; },
    removeChannel: async (removed) => { calls.push(["remove", removed]); },
  };
}

test("deal invalidation listens privately and discards broadcast payloads", async () => {
  const client = realtimeClient();
  let changes = 0;
  let connected = 0;
  let unavailable = 0;
  const unsubscribe = subscribeToDealMessageChanges(
    client, dealId.toUpperCase(), () => { changes += 1; }, () => { connected += 1; },
    () => { unavailable += 1; },
  );
  assert.deepEqual(client.calls[0], ["channel", `deal:${dealId}:messages`, {
    config: { private: true },
  }]);
  assert.equal(client.calls[1][1], "broadcast");
  assert.deepEqual(client.calls[1][2], { event: "deal_messages_changed" });
  const onBroadcast = client.calls[1][3];
  const onStatus = client.calls[2][1];
  onBroadcast({ payload: { body: "private message content" } });
  onStatus("SUBSCRIBED");
  onStatus("CHANNEL_ERROR");
  onStatus("TIMED_OUT");
  onStatus("CLOSED");
  onStatus("SUBSCRIBED");
  assert.equal(changes, 1);
  assert.equal(connected, 2);
  assert.equal(unavailable, 3);
  unsubscribe();
  unsubscribe();
  onStatus("CHANNEL_ERROR");
  await Promise.resolve();
  assert.equal(client.calls.filter(([kind]) => kind === "remove").length, 1);
  assert.equal(unavailable, 3, "unmounted subscriptions must not schedule another refresh");
});

test("campaign room invalidation is scoped to the selected campaign channel", () => {
  for (const channelName of ["main", "announcement"]) {
    const client = realtimeClient();
    const unsubscribe = subscribeToCampaignRoomMessageChanges(
      client, campaignId, channelName, () => {},
    );
    assert.deepEqual(client.calls[0], ["channel",
      `campaign:${campaignId}:channel:${channelName}:messages`,
      { config: { private: true } },
    ]);
    assert.deepEqual(client.calls[1].slice(1, 3), ["broadcast", {
      event: "campaign_room_messages_changed",
    }]);
    unsubscribe();
  }
});

test("invalid IDs are rejected before creating a Realtime channel", () => {
  const client = realtimeClient();
  assert.throws(() => subscribeToDealMessageChanges(client, "bad", () => {}), /topic/);
  assert.throws(() => subscribeToCampaignRoomMessageChanges(
    client, campaignId, "brief", () => {},
  ), /topic/);
  assert.equal(client.calls.length, 0);
});
