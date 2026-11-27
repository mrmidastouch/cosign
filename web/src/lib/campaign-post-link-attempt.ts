import { validCampaignPostLink, type CampaignPostLinkInput, type CampaignPostPlatform } from "./supabase/campaign-post-tracking.ts";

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
