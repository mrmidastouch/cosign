import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

type PublishCampaignOperation = "publish_public_campaign" | "publish_invite_only_campaign";
type PublishDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], PublishCampaignOperation> & {
      [Operation in PublishCampaignOperation]: {
        Args: { p_campaign_id: string; p_expected_version: number; p_request_id: string };
        Returns: number;
      };
    };
  };
};

export type PublishPublicCampaignInput = {
  campaignId: string;
  expectedVersion: number;
  requestId: string;
};

export async function publishPublicCampaign(
  client: SupabaseClient<Database>, input: PublishPublicCampaignInput,
): Promise<number> {
  return publishCampaign(client, input, "publish_public_campaign");
}

export async function publishInviteOnlyCampaign(
  client: SupabaseClient<Database>, input: PublishPublicCampaignInput,
): Promise<number> {
  return publishCampaign(client, input, "publish_invite_only_campaign");
}

async function publishCampaign(
  client: SupabaseClient<Database>, input: PublishPublicCampaignInput, operation: PublishCampaignOperation,
): Promise<number> {
  const pendingClient = client as unknown as SupabaseClient<PublishDatabase>;
  const { data, error } = await pendingClient.rpc(operation, {
    p_campaign_id: input.campaignId,
    p_expected_version: input.expectedVersion,
    p_request_id: input.requestId,
  });
  if (error) throw error;
  if (data !== input.expectedVersion) {
    throw new Error("Campaign publication was not confirmed by the server.");
  }
  return data;
}

export async function loadOwnCampaignPublication(
  client: SupabaseClient<Database>, campaignId: string, workspaceId?: string,
): Promise<{ state: string; publishedVersion: number | null } | null> {
  const campaign = client.from("campaigns")
    .select("state,published_version")
    .eq("id", campaignId);
  if (workspaceId) campaign.eq("brand_workspace_id", workspaceId);
  const { data, error } = await campaign.maybeSingle();
  if (error) throw error;
  return data ? {
    state: data.state, publishedVersion: data.published_version,
  } : null;
}
