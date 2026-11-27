const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const actions = new Set(["export", "request-deletion"]);
const memory = new Map();

function keyFor(userId, action) {
  if (typeof userId !== "string" || userId.length < 1 || !actions.has(action)) {
    throw new Error("Account lifecycle request scope is invalid.");
  }
  return `cosign:account-lifecycle:v1:${userId}:${action}`;
}

function validRequestId(value) {
  return typeof value === "string" && uuidPattern.test(value);
}

export function getOrCreateAccountLifecycleRequestId(
  storage,
  userId,
  action,
  makeRequestId = () => crypto.randomUUID(),
) {
  const key = keyFor(userId, action);
  let stored = null;
  try { stored = storage?.getItem(key) ?? null; } catch { /* use the in-memory fallback */ }
  stored ??= memory.get(key) ?? null;
  if (validRequestId(stored)) return stored;

  const requestId = makeRequestId();
  if (!validRequestId(requestId)) throw new Error("Account lifecycle request ID is invalid.");
  memory.set(key, requestId);
  try { storage?.setItem(key, requestId); } catch { /* retries still work for this page session */ }
  return requestId;
}

export function hasPendingAccountLifecycleRequestId(storage, userId, action) {
  const key = keyFor(userId, action);
  let stored = null;
  try { stored = storage?.getItem(key) ?? null; } catch { /* use the in-memory fallback */ }
  return validRequestId(stored) || validRequestId(memory.get(key));
}

export function clearAccountLifecycleRequestId(storage, userId, action, expectedRequestId) {
  const key = keyFor(userId, action);
  const requestId = expectedRequestId ?? null;
  let stored = null;
  try { stored = storage?.getItem(key) ?? null; } catch { /* clear the in-memory fallback below */ }
  const current = stored ?? memory.get(key) ?? null;
  if (requestId && current && current !== requestId) return;
  memory.delete(key);
  try { storage?.removeItem(key); } catch { /* no persistent storage is available */ }
}

export function clearAccountLifecycleRequestIds(storage, userId) {
  for (const action of actions) clearAccountLifecycleRequestId(storage, userId, action);
}
