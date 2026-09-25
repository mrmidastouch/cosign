import type { DealMessage } from "./supabase/deal-messages";

export type DealMessageAttempt = {
  dealId: string;
  messageId: string;
  body: string;
};

const definitiveCodes = new Set(["22023", "23505", "42501", "28000", "55000"]);
function definitive(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

// A lost response pins the message UUID and body. Reconciliation reads the
// current page first; if the ID is absent, the same RPC attempt proves it.
export class DealMessageSendSession {
  private pending: DealMessageAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: DealMessageAttempt) => Promise<string>;
  private readonly read: (dealId: string) => Promise<DealMessage[]>;
  private readonly makeMessageId: () => string;
  private readonly onPendingChange: (attempt: DealMessageAttempt | null) => void;
  constructor(
    send: (attempt: DealMessageAttempt) => Promise<string>,
    read: (dealId: string) => Promise<DealMessage[]>,
    makeMessageId: () => string = () => crypto.randomUUID(),
    onPendingChange: (attempt: DealMessageAttempt | null) => void = () => {},
  ) {
    this.send = send;
    this.read = read;
    this.makeMessageId = makeMessageId;
    this.onPendingChange = onPendingChange;
  }

  get pendingAttempt(): DealMessageAttempt | null { return this.pending; }

  restorePending(attempt: DealMessageAttempt): void {
    const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
    if (this.pending?.dealId === attempt.dealId
        && this.pending.messageId === attempt.messageId
        && this.pending.body === attempt.body) return;
    if (this.pending || this.sending || !uuid.test(attempt.dealId)
        || !uuid.test(attempt.messageId) || !attempt.body
        || attempt.body.trim() !== attempt.body
        || Array.from(attempt.body).length > 4000) {
      throw new Error("Invalid saved message attempt.");
    }
    this.pending = { ...attempt };
  }

  private setPending(attempt: DealMessageAttempt | null): void {
    this.pending = attempt;
    try { this.onPendingChange(attempt); } catch { /* In-memory retry remains available. */ }
  }

  async sendNew(dealId: string, body: string): Promise<string> {
    if (this.pending || this.sending) throw new Error("Resolve the previous message first.");
    const trimmed = body.trim();
    if (!trimmed || Array.from(body).length > 4000) {
      throw new Error("Write a message of 1–4000 characters.");
    }
    this.setPending({ dealId, messageId: this.makeMessageId(), body: trimmed });
    this.sending = true;
    try { return await this.dispatch(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<string> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no message to retry.");
    if (this.sending) throw new Error("A message is already in progress.");
    this.sending = true;
    try {
      const recent = await this.read(attempt.dealId);
      const existing = recent.find((message) => message.message_id === attempt.messageId);
      if (existing) {
        if (!existing.sent_by_me || existing.body !== attempt.body) {
          this.setPending(null);
          throw new Error("This message ID has a different saved message.");
        }
        this.setPending(null);
        return existing.message_id;
      }
      return await this.dispatch();
    } finally { this.sending = false; }
  }

  private async dispatch(): Promise<string> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no message to send.");
    try {
      const messageId = await this.send(attempt);
      if (messageId !== attempt.messageId) {
        throw new Error("The message was not confirmed by the server.");
      }
      this.setPending(null);
      return messageId;
    } catch (cause) {
      if (definitive(cause)) this.setPending(null);
      throw cause;
    }
  }
}
