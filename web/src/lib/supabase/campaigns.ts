import type { SupabaseClient } from "@supabase/supabase-js";

export type CampaignType = "tiktok_shop" | "ugc" | "meta_ads";
export type CampaignVisibility = "public" | "invite_only";

export type CreateCampaignDraftInput = {
  workspaceId: string;
  kind: CampaignType;
  visibility: CampaignVisibility;
  requestId: string;
};

// Keep requestId stable across retries when the first response is lost. The
// server returns the original campaign ID and emits only one audit event.
export async function createCampaignDraft(
  client: SupabaseClient,
  input: CreateCampaignDraftInput,
): Promise<string> {
  const { data, error } = await client.rpc("create_campaign_draft", {
    p_workspace_id: input.workspaceId,
    p_kind: input.kind,
    p_visibility: input.visibility,
    p_request_id: input.requestId,
  });
  if (error) throw error;
  if (typeof data !== "string") {
    throw new Error("Campaign draft creation was not confirmed by the server.");
  }
  return data;
}
