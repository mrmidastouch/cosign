import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "./database.types";
import { validDealId } from "./deal-messages.ts";

export type BrandOwnershipOptions = { ownerId: string; eligibleIds: string[] };
export type BrandOwnershipAttempt = { targetId: string; version: number; requestId: string };

export async function loadBrandOwnershipOptions(client: SupabaseClient<Database>, workspaceId: string) {
  const { data, error } = await client.rpc("get_brand_workspace_ownership_options", { p_workspace_id: workspaceId });
  if (error?.code === "PGRST202") return null;
  if (error) throw error;
  const row = data?.[0];
  if (!row) return null;
  if (data.length !== 1 || row.workspace_id !== workspaceId || !validDealId(row.primary_owner_user_id)
      || !Array.isArray(row.eligible_target_ids) || row.eligible_target_ids.some((id) => !validDealId(id))) {
    throw new Error("Couldn’t verify ownership options.");
  }
  return { ownerId: row.primary_owner_user_id, eligibleIds: row.eligible_target_ids };
}

export function validBrandOwnershipAttempt(value: unknown): value is BrandOwnershipAttempt {
  if (!value || typeof value !== "object") return false;
  const attempt = value as Partial<BrandOwnershipAttempt>;
  return typeof attempt.targetId === "string" && validDealId(attempt.targetId)
    && typeof attempt.requestId === "string" && validDealId(attempt.requestId)
    && typeof attempt.version === "number" && Number.isSafeInteger(attempt.version) && attempt.version > 0;
}

export async function resolveBrandOwnershipTransfer(client: SupabaseClient<Database>, input: {
  workspaceId: string; previousOwnerId: string; attempt: BrandOwnershipAttempt;
}, operation: "read" | "transfer") {
  const { workspaceId, previousOwnerId, attempt } = input;
  if (!validDealId(workspaceId) || !validDealId(previousOwnerId)
      || !validBrandOwnershipAttempt(attempt) || attempt.targetId === previousOwnerId) {
    throw new Error("Invalid ownership transfer.");
  }
  const { data, error } = await client.rpc(operation === "read"
    ? "get_my_brand_workspace_transfer_receipt" : "transfer_brand_workspace_ownership", {
    p_workspace_id: workspaceId, p_new_owner_user_id: attempt.targetId,
    p_expected_member_version: attempt.version, p_request_id: attempt.requestId,
  });
  if (error) throw error;
  if (operation === "read" && Array.isArray(data) && data.length === 0) return null;
  const row = data?.[0];
  if (!row || data.length !== 1 || row.workspace_id !== workspaceId
      || row.previous_owner_user_id !== previousOwnerId || row.new_owner_user_id !== attempt.targetId
      || !["transferred", "already_transferred"].includes(row.status)
      || !Number.isSafeInteger(row.previous_owner_version) || row.previous_owner_version < 1
      || !Number.isSafeInteger(row.new_owner_version) || row.new_owner_version < attempt.version) {
    throw new Error("Couldn’t verify the ownership transfer.");
  }
  return row;
}
