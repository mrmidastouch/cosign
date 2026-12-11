import { SUPPORT_CATEGORIES } from "./supabase/support-tickets.ts";
import type { createSupportTicket, replyToSupportTicket, transitionSupportTicket } from "./supabase/support-tickets.ts";

export type SupportCreateAttempt = Parameters<typeof createSupportTicket>[1];
export type SupportConversationAttempt =
  | ({ kind: "reply" } & Parameters<typeof replyToSupportTicket>[1])
  | ({ kind: "transition" } & Parameters<typeof transitionSupportTicket>[1]);

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function read(key: string): Record<string, unknown> | null {
  try {
    const raw = window.sessionStorage.getItem(key);
    const value: unknown = raw ? JSON.parse(raw) : null;
    return value !== null && typeof value === "object" && !Array.isArray(value)
      ? value as Record<string, unknown> : null;
  } catch {
    return null;
  }
}

export function readSupportCreateAttempt(key: string, bugReport: boolean): SupportCreateAttempt | null {
  const saved = read(key);
  if (!saved) return null;
  const category = SUPPORT_CATEGORIES.find((item) => item.value === saved.category)?.value;
  const { requestId, subject, message, clientVersion } = saved;
  if (!category || (bugReport && category !== "technical")
      || typeof requestId !== "string" || !uuid.test(requestId)
      || typeof subject !== "string" || subject.trim().length < 5 || subject.length > 140
      || typeof message !== "string" || message.trim().length < 10 || message.length > 4000
      || typeof clientVersion !== "string" || !clientVersion.trim() || clientVersion.length > 64) return null;
  return { requestId, category, subject, message, clientVersion };
}

export function readSupportConversationAttempt(
  key: string, expectedTicketId: string, staff: boolean,
): SupportConversationAttempt | null {
  const saved = read(key);
  if (!saved) return null;
  const { kind, ticketId, requestId, expectedVersion, message, nextStatus } = saved;
  if (typeof ticketId !== "string" || !uuid.test(ticketId)
      || ticketId.toLowerCase() !== expectedTicketId.toLowerCase()
      || typeof requestId !== "string" || !uuid.test(requestId)
      || typeof expectedVersion !== "number" || !Number.isSafeInteger(expectedVersion) || expectedVersion < 1) return null;
  if (kind === "reply" && typeof message === "string" && message.trim() && message.length <= 4000) {
    return { kind, ticketId, requestId, expectedVersion, message };
  }
  if (staff && kind === "transition" && (nextStatus === "resolved" || nextStatus === "awaiting_user")) {
    return { kind, ticketId, requestId, expectedVersion, nextStatus };
  }
  return null;
}

export function saveSupportWriteAttempt(key: string, attempt: SupportCreateAttempt | SupportConversationAttempt): void {
  try {
    window.sessionStorage.setItem(key, JSON.stringify(attempt));
  } catch { /* The mounted form can still retry in memory. */ }
}

export function clearSupportWriteAttempt(key: string, requestId: string): void {
  if (read(key)?.requestId !== requestId) return;
  try {
    window.sessionStorage.removeItem(key);
  } catch { /* A retained attempt can only retry the same action. */ }
}
