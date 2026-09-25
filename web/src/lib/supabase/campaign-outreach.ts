import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type CampaignOutreachRequest = {
  workspaceId: string;
  campaignId: string;
  expectedVersion: number;
  creatorProfileId: string;
  requestId: string;
  messageId: string;
  message: string;
};

type PendingDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "send_campaign_outreach_offer"> & {
      send_campaign_outreach_offer: {
        Args: {
          p_workspace_id: string;
          p_campaign_id: string;
          p_expected_version: number;
          p_creator_profile_id: string;
          p_request_id: string;
          p_message_id: string;
          p_message: string;
        };
        Returns: string;
      };
    };
  };
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

// Migration thirty-seven is hosted. The server rechecks the workspace,
// published campaign version, and Creator eligibility before creating a deal.
export async function sendCampaignOutreachOffer(
  client: SupabaseClient<Database>, request: CampaignOutreachRequest,
): Promise<string> {
  const message = request.message.trim();
  if (![request.workspaceId, request.campaignId, request.creatorProfileId,
    request.requestId, request.messageId].every((value) => uuid.test(value))
      || !Number.isInteger(request.expectedVersion) || request.expectedVersion < 1
      || !message || Array.from(message).length > 4000) {
    throw new Error("Invalid campaign outreach request.");
  }
  const pendingClient = client as unknown as SupabaseClient<PendingDatabase>;
  const { data, error } = await pendingClient.rpc("send_campaign_outreach_offer", {
    p_workspace_id: request.workspaceId.toLowerCase(),
    p_campaign_id: request.campaignId.toLowerCase(),
    p_expected_version: request.expectedVersion,
    p_creator_profile_id: request.creatorProfileId.toLowerCase(),
    p_request_id: request.requestId.toLowerCase(),
    p_message_id: request.messageId.toLowerCase(),
    p_message: message,
  });
  if (error) throw error;
  if (typeof data !== "string" || !uuid.test(data)) {
    throw new Error("The outreach offer was not confirmed by the server.");
  }
  return data.toLowerCase();
}
