import type { CampaignRoomChannel } from "./supabase/campaign-room";

type DraftStorage = Pick<Storage, "getItem" | "setItem" | "removeItem">;

export function campaignRoomDraftKey(
  roomKey: string, channel: CampaignRoomChannel,
): string {
  return `${roomKey}:draft:${channel}`;
}

export function readCampaignRoomDraft(
  storage: DraftStorage, key: string,
): string {
  try {
    const draft = storage.getItem(key) ?? "";
    if (Array.from(draft).length <= 4000) return draft;
    storage.removeItem(key);
  } catch { /* Storage can be unavailable in private browsing. */ }
  return "";
}

export function writeCampaignRoomDraft(
  storage: DraftStorage, key: string, draft: string,
): boolean {
  if (Array.from(draft).length > 4000) return false;
  try {
    if (draft) storage.setItem(key, draft);
    else storage.removeItem(key);
    return true;
  } catch { /* Draft persistence is best effort. */ }
  return false;
}

export function clearConfirmedCampaignRoomDraft(
  storage: DraftStorage, key: string, confirmedBody: string,
): boolean {
  if (!confirmedBody || readCampaignRoomDraft(storage, key).trim() !== confirmedBody) return false;
  return writeCampaignRoomDraft(storage, key, "");
}
