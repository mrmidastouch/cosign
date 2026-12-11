import type { DealMessageReceipt } from "./supabase/deal-messages";

export type DealMessageAttempt = {
  dealId: string;
  messageId: string;
  body: string;
};

export const DEAL_MESSAGE_MAX_LENGTH = 4000;

// HTMLTextAreaElement.maxLength counts UTF-16 code units, while the message
// RPC and this session validate Unicode characters. Keep the web composer on
// the same 4,000-character limit without cutting emoji in half or early.
export function limitDealMessageInput(value: string): string {
  const characters = Array.from(value);
  return characters.length > DEAL_MESSAGE_MAX_LENGTH
    ? characters.slice(0, DEAL_MESSAGE_MAX_LENGTH).join("")
    : value;
}

const definitiveCodes = new Set(["22023", "23505", "42501", "28000", "55000"]);
function definitive(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

// A lost response pins the message UUID and body. The exact sender receipt
// can confirm a committed message independently of the displayed history.
export class DealMessageSendSession {
  private pending: DealMessageAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: DealMessageAttempt) => Promise<string>;
  private readonly read: (dealId: string, messageId: string) => Promise<DealMessageReceipt | null>;
  private readonly makeMessageId: () => string;
  private readonly onPendingChange: (attempt: DealMessageAttempt | null) => void;
  constructor(
    send: (attempt: DealMessageAttempt) => Promise<string>,
    read: (dealId: string, messageId: string) => Promise<DealMessageReceipt | null>,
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
        || Array.from(attempt.body).length > DEAL_MESSAGE_MAX_LENGTH) {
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
    if (!trimmed || Array.from(body).length > DEAL_MESSAGE_MAX_LENGTH) {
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
      let confirmed: string | null;
      try {
        confirmed = await this.matchReceipt(attempt);
      } catch (cause) {
        if (!this.pending || definitive(cause)) throw cause;
        // On an explicit retry, the send RPC can still recover the exact
        // attempt when the receipt service is temporarily unavailable.
        confirmed = null;
      }
      return confirmed ?? await this.dispatch();
    } finally { this.sending = false; }
  }

  /** Confirm an uncertain attempt with a read only; never dispatch a retry. */
  async confirmPendingByRead(): Promise<string | null> {
    const attempt = this.pending;
    if (!attempt || this.sending) return null;
    this.sending = true;
    try { return await this.matchReceipt(attempt); }
    finally { this.sending = false; }
  }

  private async matchReceipt(attempt: DealMessageAttempt): Promise<string | null> {
    const receipt = await this.read(attempt.dealId, attempt.messageId);
    if (!receipt) return null;
    if (receipt.message_id !== attempt.messageId || !receipt.sent_by_me || receipt.body !== attempt.body) {
      this.setPending(null);
      throw Object.assign(new Error("This message ID has a different saved message."), { code: "23505" });
    }
    this.setPending(null);
    return receipt.message_id;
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
