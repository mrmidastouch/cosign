import { validCampaignPostLink, type CampaignPostLinkInput, type CampaignPostPlatform, type CreatorCampaignPostCandidate, type CreatorCampaignPostLinkReceipt } from "./supabase/campaign-post-tracking.ts";

type Scope = { userID: string; dealID: string; platform: CampaignPostPlatform };
type StorageLike = Pick<Storage, "length" | "key" | "getItem" | "setItem" | "removeItem">;

function prefix({ userID, dealID, platform }: Scope): string {
  return `cosign:campaign-post-link:v1:${userID.toLowerCase()}:${dealID.toLowerCase()}:${platform}:`;
}

function keyFor(scope: Scope, { connectionID, contentID }: Pick<CampaignPostLinkInput, "connectionID" | "contentID">) {
  return `${prefix(scope)}${connectionID.toLowerCase()}:${contentID}`;
}

export function readPendingCampaignPostLinks(storage: StorageLike, scope: Scope): CampaignPostLinkInput[] {
  const keyPrefix = prefix(scope);
  const attempts: CampaignPostLinkInput[] = [];
  for (let index = 0; index < storage.length; index++) {
    const key = storage.key(index);
    if (!key?.startsWith(keyPrefix)) continue;
    const [connectionID, contentID, extra] = key.slice(keyPrefix.length).split(":");
    const requestID = storage.getItem(key);
    if (!connectionID || !contentID || extra !== undefined || !requestID) continue;
    const attempt = { dealID: scope.dealID, platform: scope.platform, connectionID, contentID, requestID };
    if (validCampaignPostLink(attempt)) attempts.push({ ...attempt, requestID: requestID.toLowerCase() });
  }
  return attempts;
}

export function pinCampaignPostLink(
  storage: StorageLike, scope: Scope, connectionID: string, contentID: string,
  makeRequestID: () => string = () => crypto.randomUUID(),
): CampaignPostLinkInput {
  const key = keyFor(scope, { connectionID, contentID });
  const stored = storage.getItem(key);
  const attempt = { dealID: scope.dealID, platform: scope.platform, connectionID: connectionID.toLowerCase(),
    contentID, requestID: (stored ?? makeRequestID()).toLowerCase() };
  if (stored && !validCampaignPostLink(attempt)) attempt.requestID = makeRequestID().toLowerCase();
  if (!validCampaignPostLink(attempt)) throw new Error("invalid_campaign_post_request");
  storage.setItem(key, attempt.requestID);
  return attempt;
}

export function clearCampaignPostLink(storage: StorageLike, scope: Scope, attempt: CampaignPostLinkInput): void {
  const key = keyFor(scope, attempt);
  if (storage.getItem(key)?.toLowerCase() === attempt.requestID.toLowerCase()) storage.removeItem(key);
}

/** A retry must still target the selected account and a linkable current-feed post. */
export function canRetryCampaignPostLink(
  attempt: CampaignPostLinkInput,
  candidates: CreatorCampaignPostCandidate[],
): boolean {
  return candidates.some((post) => post.deal_id.toLowerCase() === attempt.dealID.toLowerCase()
    && post.connection_id.toLowerCase() === attempt.connectionID.toLowerCase()
    && post.provider_content_id === attempt.contentID
    && post.has_video_list_scope && post.is_in_latest_sync && !post.linked_at);
}

/** Receipt checks never write; an explicit retry rereads eligibility before sending. */
export async function recoverCampaignPostLink(
  attempt: CampaignPostLinkInput,
  mode: "check" | "retry",
  operations: {
    read: () => Promise<CreatorCampaignPostLinkReceipt | null | "unsupported">;
    candidates: () => Promise<CreatorCampaignPostCandidate[]>;
    send: () => Promise<CreatorCampaignPostLinkReceipt>;
  },
): Promise<CreatorCampaignPostLinkReceipt | "missing" | "unsupported" | "ineligible"> {
  const receipt = await operations.read();
  if (receipt && receipt !== "unsupported") return receipt;
  if (mode === "check") return receipt === "unsupported" ? "unsupported" : "missing";
  if (!canRetryCampaignPostLink(attempt, await operations.candidates())) return "ineligible";
  try {
    return await operations.send();
  } catch (cause) {
    const saved = await operations.read().catch(() => null);
    if (saved && saved !== "unsupported") return saved;
    throw cause;
  }
}
