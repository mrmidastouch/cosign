import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";

export type SocialPlatform =
  | "tiktok"
  | "tiktok_shop"
  | "instagram"
  | "facebook"
  | "youtube";

export type SocialConnectionState =
  | "authorization_pending"
  | "connected"
  | "sync_pending"
  | "healthy"
  | "permission_limited"
  | "disconnected"
  | "revoked"
  | "provider_unavailable";

export type CreatorSocialConnection = {
  id: string;
  creator_user_id: string;
  platform: SocialPlatform;
  provider_account_id: string | null;
  display_handle: string | null;
  state: SocialConnectionState;
  ownership_verified_at: string | null;
  last_synced_at: string | null;
};

export async function listCreatorConnections(
  client: SupabaseClient<Database>,
  creatorUserId: string,
): Promise<CreatorSocialConnection[]> {
  const { data, error } = await client
    .from("creator_social_connections")
    .select("id,creator_user_id,platform,provider_account_id,display_handle,state,ownership_verified_at,last_synced_at")
    .eq("creator_user_id", creatorUserId)
    .order("created_at");
  if (error) throw error;
  return (data ?? []) as CreatorSocialConnection[];
}

export type SubmitCampaignApplicationInput = {
  campaignId: string;
  expectedPublishedVersion: number;
  selectedConnectionIds: string[];
  pitch: string | null;
  requestId: string;
};

// The server requires a completed creator identity and real provider-verified
// account records where the published campaign requires them. Keep requestId
// and all inputs unchanged after an unknown result.
export async function submitCampaignApplication(
  client: SupabaseClient<Database>,
  input: SubmitCampaignApplicationInput,
): Promise<string> {
  const { data, error } = await client.rpc("submit_campaign_application", {
    p_campaign_id: input.campaignId,
    p_expected_published_version: input.expectedPublishedVersion,
    p_selected_connection_ids: input.selectedConnectionIds,
    // The RPC normalizes an empty pitch to NULL. Send a string because the
    // generated PostgREST signature requires this argument to be present.
    p_pitch: input.pitch ?? "",
    p_request_id: input.requestId,
  });
  if (error) throw error;
  if (typeof data !== "string") {
    throw new Error("Campaign application was not confirmed by the server.");
  }
  return data;
}

// A creator can check only their own receipt for one campaign/version. Brand
// review state remains in the brand queue and never becomes a Deals tracker.
export async function getApplicationReceipt(
  client: SupabaseClient<Database>,
  campaignId: string,
  campaignVersion: number,
): Promise<string | null> {
  const { data, error } = await client.rpc("get_application_receipt", {
    p_campaign_id: campaignId,
    p_campaign_version: campaignVersion,
  });
  if (error) throw error;
  if (data !== null && typeof data !== "string") {
    throw new Error("Campaign application receipt was not confirmed by the server.");
  }
  return data;
}

export type ApplicationState =
  | "submitted"
  | "under_review"
  | "accepted"
  | "passed"
  | "withdrawn_by_creator"
  | "campaign_closed";

export type BrandApplication = {
  id: string;
  campaign_id: string;
  campaign_version: number;
  creator_profile_id: string;
  state: ApplicationState;
  pitch: string | null;
  submitted_at: string;
};

export type SelectedApplicationAccount = {
  position: number;
  connection: CreatorSocialConnection;
};

// RLS exposes the applicant queue only to active members of its brand.
export async function listBrandApplications(
  client: SupabaseClient<Database>,
  campaignId: string,
): Promise<BrandApplication[]> {
  const { data, error } = await client
    .from("campaign_applications")
    .select("id,campaign_id,campaign_version,creator_profile_id,state,pitch,submitted_at")
    .eq("campaign_id", campaignId)
    .order("submitted_at", { ascending: false });
  if (error) throw error;
  return (data ?? []) as BrandApplication[];
}

export async function loadSelectedApplicationAccounts(
  client: SupabaseClient<Database>,
  applicationId: string,
): Promise<SelectedApplicationAccount[]> {
  const selections = await client
    .from("application_account_selections")
    .select("connection_id,position")
    .eq("application_id", applicationId)
    .order("position");
  if (selections.error) throw selections.error;
  const rows = (selections.data ?? []) as {
    connection_id: string;
    position: number;
  }[];
  if (rows.length === 0) return [];
  const connections = await client
    .from("creator_social_connections")
    .select("id,creator_user_id,platform,provider_account_id,display_handle,state,ownership_verified_at,last_synced_at")
    .in("id", rows.map((row) => row.connection_id));
  if (connections.error) throw connections.error;
  const byId = new Map(
    ((connections.data ?? []) as CreatorSocialConnection[])
      .map((connection) => [connection.id, connection]),
  );
  return rows.map((row) => {
    const connection = byId.get(row.connection_id);
    if (!connection) {
      throw new Error("An application account is no longer available.");
    }
    return { position: row.position, connection };
  });
}
