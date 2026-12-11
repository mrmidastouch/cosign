export type CampaignApplicationDraft = {
  campaignId: string;
  expectedPublishedVersion: number;
  selectedConnectionIds: string[];
  pitch: string;
};

export type RestoredCampaignApplicationDraft = {
  selectedConnectionIds: string[];
  pitch: string;
  unavailableSelectionCount: number;
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

/**
 * Parse a tab-local draft only for its exact Creator, campaign, and published
 * brief version. Account IDs are then intersected with the current set of
 * provider-verified accounts before the form can submit them.
 */
export function restoreCampaignApplicationDraft(
  value: unknown,
  campaignId: string,
  publishedVersion: number,
  eligibleConnectionIds: readonly string[],
): RestoredCampaignApplicationDraft | null {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return null;
  const draft = value as Partial<CampaignApplicationDraft>;
  if (typeof draft.campaignId !== "string" || !uuid.test(draft.campaignId)
      || draft.campaignId.toLowerCase() !== campaignId.toLowerCase()
      || !Number.isSafeInteger(draft.expectedPublishedVersion)
      || draft.expectedPublishedVersion !== publishedVersion
      || !Array.isArray(draft.selectedConnectionIds)
      || draft.selectedConnectionIds.length > 10
      || !draft.selectedConnectionIds.every((id) => typeof id === "string" && uuid.test(id))
      || new Set(draft.selectedConnectionIds.map((id) => id.toLowerCase())).size
        !== draft.selectedConnectionIds.length
      || typeof draft.pitch !== "string" || draft.pitch.length > 1500) {
    return null;
  }

  const eligible = new Set(eligibleConnectionIds.map((id) => id.toLowerCase()));
  const selectedConnectionIds = draft.selectedConnectionIds
    .map((id) => id.toLowerCase())
    .filter((id) => eligible.has(id));

  return {
    selectedConnectionIds,
    pitch: draft.pitch,
    unavailableSelectionCount: draft.selectedConnectionIds.length - selectedConnectionIds.length,
  };
}

export function createCampaignApplicationDraft(
  campaignId: string,
  publishedVersion: number,
  selectedConnectionIds: readonly string[],
  pitch: string,
): CampaignApplicationDraft {
  return {
    campaignId: campaignId.toLowerCase(),
    expectedPublishedVersion: publishedVersion,
    selectedConnectionIds: [...selectedConnectionIds].map((id) => id.toLowerCase()),
    pitch,
  };
}

/** Carry only the Creator's writing to a newer, explicitly reviewed brief. */
export function restoreCampaignApplicationPitch(
  value: unknown, campaignId: string, publishedVersion: number,
): string | null {
  if (typeof value !== "object" || value === null || !("expectedPublishedVersion" in value)) return null;
  const previousVersion = value.expectedPublishedVersion;
  if (!Number.isSafeInteger(publishedVersion) || typeof previousVersion !== "number" || !Number.isSafeInteger(previousVersion)
      || previousVersion < 1 || previousVersion >= publishedVersion) return null;
  return restoreCampaignApplicationDraft(value, campaignId, previousVersion, [])?.pitch || null;
}
