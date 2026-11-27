const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const campaignKinds = new Set(["tiktok_shop", "ugc", "meta_ads"]);
const campaignVisibilities = new Set(["public", "invite_only"]);
const memory = new Map();

function keyFor(userId, workspaceId) {
  if (typeof userId !== "string" || !uuidPattern.test(userId)
      || typeof workspaceId !== "string" || !uuidPattern.test(workspaceId)) {
    throw new Error("Campaign draft creation scope is invalid.");
  }
  return `cosign:campaign-create:v1:${userId.toLowerCase()}:${workspaceId.toLowerCase()}`;
}

function read(storage, key) {
  let stored = null;
  try { stored = storage?.getItem(key) ?? null; } catch { /* use the in-memory fallback */ }
  stored ??= memory.get(key) ?? null;
  if (typeof stored !== "string") return null;
  try {
    const value = JSON.parse(stored);
    const visibility = value?.visibility === undefined ? "public" : value.visibility;
    return value && typeof value === "object" && !Array.isArray(value)
      && campaignKinds.has(value.kind) && campaignVisibilities.has(visibility) && uuidPattern.test(value.requestId)
      ? { kind: value.kind, visibility, requestId: value.requestId.toLowerCase() }
      : null;
  } catch { return null; }
}

export function readPendingBrandCampaignCreate(storage, userId, workspaceId) {
  const key = keyFor(userId, workspaceId);
  const attempt = read(storage, key);
  if (attempt) return attempt;
  memory.delete(key);
  try { storage?.removeItem(key); } catch { /* no persistent storage is available */ }
  return null;
}

export function getOrCreateBrandCampaignCreateAttempt(
  storage, userId, workspaceId, { kind, visibility }, makeRequestId = () => crypto.randomUUID(),
) {
  const key = keyFor(userId, workspaceId);
  if (!campaignKinds.has(kind) || !campaignVisibilities.has(visibility)) {
    throw new Error("Campaign draft format or visibility is invalid.");
  }
  const existing = readPendingBrandCampaignCreate(storage, userId, workspaceId);
  if (existing) {
    if (existing.kind !== kind || existing.visibility !== visibility) {
      throw new Error("Resolve the pending campaign draft creation before starting another campaign.");
    }
    return existing;
  }
  const requestId = makeRequestId();
  if (typeof requestId !== "string" || !uuidPattern.test(requestId)) {
    throw new Error("Campaign draft request ID is invalid.");
  }
  const attempt = { kind, visibility, requestId: requestId.toLowerCase() };
  const value = JSON.stringify(attempt);
  memory.set(key, value);
  try { storage?.setItem(key, value); } catch { /* retries still work for this page session */ }
  return attempt;
}

export function clearBrandCampaignCreateAttempt(storage, userId, workspaceId, expectedRequestId) {
  const key = keyFor(userId, workspaceId);
  const current = read(storage, key);
  if (expectedRequestId && current && current.requestId !== expectedRequestId.toLowerCase()) return;
  memory.delete(key);
  try { storage?.removeItem(key); } catch { /* no persistent storage is available */ }
}
