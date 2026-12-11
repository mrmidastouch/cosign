import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function subscribeToInvalidation(
  client: SupabaseClient<Database>, topic: string, event: string,
  onChange: () => void, onConnected?: () => void, onUnavailable?: () => void,
): () => void {
  const channel = client.channel(topic, { config: { private: true } });
  // Broadcasts are deliberately treated as payload-free invalidations. Message
  // bodies are always loaded from the participant-authorized list RPC.
  channel.on("broadcast", { event }, () => onChange());
  let active = true;
  channel.subscribe((status) => {
    if (!active) return;
    if (status === "SUBSCRIBED") onConnected?.();
    else if (status === "CHANNEL_ERROR" || status === "TIMED_OUT" || status === "CLOSED") {
      // Reconcile immediately when a private channel drops so the conversation
      // catches messages that arrived during the gap instead of waiting for
      // the periodic fallback poll.
      onUnavailable?.();
    }
  });
  return () => {
    if (!active) return;
    active = false;
    void client.removeChannel(channel);
  };
}

export function subscribeToDealMessageChanges(
  client: SupabaseClient<Database>, dealId: string,
  onChange: () => void, onConnected?: () => void, onUnavailable?: () => void,
): () => void {
  if (!uuidPattern.test(dealId)) throw new Error("Invalid deal message topic.");
  return subscribeToInvalidation(
    client, `deal:${dealId.toLowerCase()}:messages`, "deal_messages_changed",
    onChange, onConnected, onUnavailable,
  );
}

export type CampaignMessageChannel = "main" | "announcement";

export function subscribeToCampaignRoomMessageChanges(
  client: SupabaseClient<Database>, campaignId: string,
  channel: CampaignMessageChannel, onChange: () => void,
  onConnected?: () => void, onUnavailable?: () => void,
): () => void {
  if (!uuidPattern.test(campaignId)
      || (channel !== "main" && channel !== "announcement")) {
    throw new Error("Invalid campaign message topic.");
  }
  return subscribeToInvalidation(
    client,
    `campaign:${campaignId.toLowerCase()}:channel:${channel}:messages`,
    "campaign_room_messages_changed", onChange, onConnected, onUnavailable,
  );
}
