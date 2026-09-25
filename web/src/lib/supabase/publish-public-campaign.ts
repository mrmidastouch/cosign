import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

// Migration twenty-one is hosted. Keep publishing in the unrouted Brand
// preview until work-email proof and Shop-media access pass live tests.
type PublishDatabase = Omit<Database, "public"> & {
  public: Omit<Database["public"], "Functions"> & {
    Functions: Omit<Database["public"]["Functions"], "publish_public_campaign"> & {
      publish_public_campaign: {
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
  const pendingClient = client as unknown as SupabaseClient<PublishDatabase>;
  const { data, error } = await pendingClient.rpc("publish_public_campaign", {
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
  client: SupabaseClient<Database>, campaignId: string,
): Promise<{ state: string; publishedVersion: number | null } | null> {
  const { data, error } = await client.from("campaigns")
    .select("state,published_version")
    .eq("id", campaignId)
    .maybeSingle();
  if (error) throw error;
  return data ? {
    state: data.state, publishedVersion: data.published_version,
  } : null;
}
