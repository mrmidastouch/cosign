const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const memory = new Map();

function keyFor(scope) {
  if (!scope || !uuidPattern.test(scope.userId) || !uuidPattern.test(scope.workspaceId)
      || !uuidPattern.test(scope.campaignId)) {
    throw new Error("Campaign publication scope is invalid.");
  }
  return `cosign:campaign-publish:v1:${scope.userId.toLowerCase()}:${scope.workspaceId.toLowerCase()}:${scope.campaignId.toLowerCase()}`;
}

export function brandCampaignPublishAttemptKey(scope) {
  return keyFor(scope);
}

function parseAttempt(raw) {
  if (typeof raw !== "string") return null;
  try {
    const value = JSON.parse(raw);
    return value && typeof value === "object" && !Array.isArray(value)
      && Number.isSafeInteger(value.expectedVersion) && value.expectedVersion > 0
      && typeof value.requestId === "string" && uuidPattern.test(value.requestId)
      ? { expectedVersion: value.expectedVersion, requestId: value.requestId.toLowerCase() }
      : null;
  } catch { return null; }
}

export function readPendingBrandCampaignPublish(storage, scope) {
  const key = keyFor(scope);
  let stored = null;
  try { stored = storage?.getItem(key) ?? null; } catch { /* use this-tab memory if possible */ }
  stored ??= memory.get(key) ?? null;
  if (stored === null) return null;
  const attempt = parseAttempt(stored);
  if (attempt) return attempt;
  memory.delete(key);
  try { storage?.removeItem(key); } catch { /* corrupt data is ignored */ }
  return null;
}

export function savePendingBrandCampaignPublish(storage, scope, attempt) {
  const key = keyFor(scope);
  if (!attempt || !Number.isSafeInteger(attempt.expectedVersion) || attempt.expectedVersion < 1
      || typeof attempt.requestId !== "string" || !uuidPattern.test(attempt.requestId)) {
    throw new Error("The publication retry could not be saved, so nothing was published. Enable browser session storage and try again.");
  }
  const value = JSON.stringify({
    expectedVersion: attempt.expectedVersion,
    requestId: attempt.requestId.toLowerCase(),
  });
  try {
    if (!storage) throw new Error("Session storage is unavailable.");
    storage.setItem(key, value);
    memory.set(key, value);
  } catch {
    memory.delete(key);
    throw new Error("The publication retry could not be saved, so nothing was published. Enable browser session storage and try again.");
  }
}

export function clearPendingBrandCampaignPublish(storage, scope, expectedRequestId) {
  const key = keyFor(scope);
  const current = readPendingBrandCampaignPublish(storage, scope);
  if (expectedRequestId && current?.requestId !== expectedRequestId.toLowerCase()) return;
  memory.delete(key);
  try { storage?.removeItem(key); } catch { /* a retained exact key is safe to retry */ }
}
