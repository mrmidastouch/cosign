const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const memory = new Map<string, string>();

export type SupportTicketAssignmentAttempt = {
  ticketId: string;
  assigneeUserId: string | null;
  requestId: string;
};

function keyFor(userId: string, ticketId: string): string {
  if (!uuidPattern.test(userId) || !uuidPattern.test(ticketId)) {
    throw new Error("Support assignment scope is invalid.");
  }
  return `cosign:support-assignment:v1:${userId.toLowerCase()}:${ticketId.toLowerCase()}`;
}

function parse(raw: string | null): SupportTicketAssignmentAttempt | null {
  if (!raw) return null;
  try {
    const value = JSON.parse(raw);
    return value && typeof value === "object" && !Array.isArray(value)
      && typeof value.ticketId === "string" && uuidPattern.test(value.ticketId)
      && (value.assigneeUserId === null
        || (typeof value.assigneeUserId === "string" && uuidPattern.test(value.assigneeUserId)))
      && typeof value.requestId === "string" && uuidPattern.test(value.requestId)
      ? {
        ticketId: value.ticketId.toLowerCase(),
        assigneeUserId: value.assigneeUserId?.toLowerCase() ?? null,
        requestId: value.requestId.toLowerCase(),
      }
      : null;
  } catch {
    return null;
  }
}

export function readPendingSupportTicketAssignment(
  storage: Pick<Storage, "getItem" | "removeItem"> | null | undefined,
  userId: string,
  ticketId: string,
): SupportTicketAssignmentAttempt | null {
  const key = keyFor(userId, ticketId);
  let stored: string | null = null;
  try { stored = storage?.getItem(key) ?? null; } catch { /* fall back to this-page memory */ }
  stored ??= memory.get(key) ?? null;
  if (stored === null) return null;
  const attempt = parse(stored);
  if (attempt?.ticketId === ticketId.toLowerCase()) return attempt;
  memory.delete(key);
  try { storage?.removeItem(key); } catch { /* corrupt data is ignored */ }
  return null;
}

export function savePendingSupportTicketAssignment(
  storage: Pick<Storage, "setItem"> | null | undefined,
  userId: string,
  attempt: SupportTicketAssignmentAttempt,
): void {
  const key = keyFor(userId, attempt.ticketId);
  if (!uuidPattern.test(attempt.requestId)
      || (attempt.assigneeUserId !== null && !uuidPattern.test(attempt.assigneeUserId))) {
    throw new Error("Support assignment retry details are invalid.");
  }
  const value = JSON.stringify({
    ticketId: attempt.ticketId.toLowerCase(),
    assigneeUserId: attempt.assigneeUserId?.toLowerCase() ?? null,
    requestId: attempt.requestId.toLowerCase(),
  });
  try {
    if (!storage) throw new Error("Session storage is unavailable.");
    storage.setItem(key, value);
    memory.set(key, value);
  } catch {
    memory.delete(key);
    throw new Error("The retry key could not be saved, so the assignment was not sent. Enable browser session storage and try again.");
  }
}

export function clearPendingSupportTicketAssignment(
  storage: Pick<Storage, "getItem" | "removeItem"> | null | undefined,
  userId: string,
  ticketId: string,
  expectedRequestId?: string,
): void {
  const key = keyFor(userId, ticketId);
  if (expectedRequestId) {
    const current = readPendingSupportTicketAssignment(storage, userId, ticketId);
    if (current?.requestId !== expectedRequestId.toLowerCase()) return;
  }
  memory.delete(key);
  try { storage?.removeItem(key); } catch { /* a retained key can only retry its exact action */ }
}
