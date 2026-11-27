"use server";

import { brandCampaignEditorMode, preserveDelegatedDraftFields } from "@/lib/brand-campaign-editor-access";
import { brandCampaignPreviewReady } from "@/lib/onboarding-preview-gate";
import { findAssignedBrandCampaignSummary } from "@/lib/supabase/brand-campaign-summaries";
import { loadCampaignSnapshot, saveCampaignDraft, type SaveCampaignDraftInput } from "@/lib/supabase/campaigns";
import { createServerSupabaseClient } from "@/lib/supabase/server";

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const definitiveCodes = new Set(["22023", "23505", "23514", "42501", "55000", "40001", "P0001", "28000"]);

export async function saveAssignedCampaignDraft(
  userId: string, workspaceId: string, draft: SaveCampaignDraftInput,
): Promise<{ version: number } | { code: string }> {
  if (!brandCampaignPreviewReady()) return { code: "42501" };
  if (!uuid.test(userId) || !uuid.test(workspaceId) || !draft || !uuid.test(draft.campaignId) ||
      !uuid.test(draft.requestId) || !Number.isInteger(draft.expectedVersion) ||
      draft.expectedVersion < 1 || draft.expectedVersion >= 2147483647) return { code: "22023" };
  const input = { ...draft, campaignId: draft.campaignId.toLowerCase() };
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || data.user?.id !== userId.toLowerCase()) return { code: "42501" };

  try {
    const assignment = await findAssignedBrandCampaignSummary(client, workspaceId, input.campaignId);
    if (!assignment || brandCampaignEditorMode(false, input.kind, assignment.campaign_state, assignment) !== "assigned") {
      return { code: "42501" };
    }
    try {
      return { version: await saveCampaignDraft(client, input, "assigned") };
    } catch (cause) {
      if (!cause || typeof cause !== "object" || !("code" in cause) || cause.code !== "PGRST202") throw cause;
    }
    // Older servers need the protected values sent back from the exact base.
    // The scoped writer preserves them without a separate client-side read.
    const base = await loadCampaignSnapshot(client, input.campaignId, input.expectedVersion);
    const protectedDraft = base ? preserveDelegatedDraftFields(workspaceId.toLowerCase(), input, base) : null;
    if (!protectedDraft) return { code: "42501" };
    return { version: await saveCampaignDraft(client, protectedDraft) };
  } catch (cause) {
    const code = cause && typeof cause === "object" && "code" in cause ? cause.code : null;
    if (typeof code === "string" && definitiveCodes.has(code)) return { code };
    // Keep unknown results retryable without serializing private fields or errors.
    throw new Error("Draft save could not be confirmed.");
  }
}
