import type { CampaignRoomChannel } from "./supabase/campaign-room";
import type { DealMessage } from "./supabase/deal-messages";

export type CampaignRoomAttempt = {
  campaignId: string;
  messageId: string;
  channel: CampaignRoomChannel;
  body: string;
};

const definitiveCodes = new Set(["22023", "23505", "42501", "28000", "55000"]);
function definitive(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

// The request ID, channel, and body stay fixed after an uncertain result.
export class CampaignRoomSendSession {
  private pending: CampaignRoomAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: CampaignRoomAttempt) => Promise<string>;
  private readonly read: (
    campaignId: string, channel: CampaignRoomChannel
  ) => Promise<DealMessage[]>;
  private readonly makeMessageId: () => string;
  private readonly onPendingChange: (attempt: CampaignRoomAttempt | null) => void;
  constructor(
    send: (attempt: CampaignRoomAttempt) => Promise<string>,
    read: (
      campaignId: string, channel: CampaignRoomChannel
    ) => Promise<DealMessage[]>,
    makeMessageId: () => string = () => crypto.randomUUID(),
    onPendingChange: (
      attempt: CampaignRoomAttempt | null
    ) => void = () => {},
  ) {
    this.send = send;
    this.read = read;
    this.makeMessageId = makeMessageId;
    this.onPendingChange = onPendingChange;
  }

  get pendingAttempt(): CampaignRoomAttempt | null { return this.pending; }

  confirmFromHistory(
    campaignId: string, channel: CampaignRoomChannel, messages: DealMessage[],
  ): boolean {
    const attempt = this.pending;
    if (!attempt || attempt.campaignId !== campaignId || attempt.channel !== channel) return false;
    const saved = messages.find((message) => message.message_id === attempt.messageId);
    if (!saved || !saved.sent_by_me || saved.body !== attempt.body) return false;
    this.setPending(null);
    return true;
  }

  restorePending(attempt: CampaignRoomAttempt): void {
    const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
    if (this.pending?.campaignId === attempt.campaignId
        && this.pending.messageId === attempt.messageId
        && this.pending.channel === attempt.channel
        && this.pending.body === attempt.body) return;
    if (this.pending || this.sending || !uuid.test(attempt.campaignId)
        || !uuid.test(attempt.messageId)
        || !["main", "announcement"].includes(attempt.channel)
        || !attempt.body || attempt.body.trim() !== attempt.body
        || Array.from(attempt.body).length > 4000) {
      throw new Error("Invalid saved campaign room attempt.");
    }
    this.pending = { ...attempt };
  }

  private setPending(attempt: CampaignRoomAttempt | null): void {
    this.pending = attempt;
    try { this.onPendingChange(attempt); } catch { /* In-memory retry remains. */ }
  }

  async sendNew(
    campaignId: string, channel: CampaignRoomChannel, body: string,
  ): Promise<string> {
    if (this.pending || this.sending) throw new Error("Resolve the previous message first.");
    const trimmed = body.trim();
    if (!trimmed || Array.from(body).length > 4000) {
      throw new Error("Write a message of 1–4000 characters.");
    }
    this.setPending({
      campaignId, channel, messageId: this.makeMessageId(), body: trimmed,
    });
    this.sending = true;
    try { return await this.dispatch(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<string> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no room message to retry.");
    if (this.sending) throw new Error("A message is already in progress.");
    this.sending = true;
    try {
      let recent: DealMessage[];
      try {
        recent = await this.read(attempt.campaignId, attempt.channel);
      } catch (cause) {
        // An authorization failure is not a transient history outage. Let the
        // mounted room close instead of attempting another send after access
        // or the signed-in session has been revoked.
        if (typeof cause === "object" && cause !== null && "code" in cause
            && (cause.code === "42501" || cause.code === "28000")) throw cause;
        // The room RPC is idempotent for this exact message ID, channel,
        // owner, and body. If history is unavailable, let that RPC confirm
        // the pinned attempt instead of trapping the user in retry.
        return await this.dispatch();
      }
      const existing = recent.find((row) => row.message_id === attempt.messageId);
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
      const confirmed = await this.send(attempt);
      if (confirmed !== attempt.messageId) {
        throw new Error("The message was not confirmed by the server.");
      }
      this.setPending(null);
      return confirmed;
    } catch (cause) {
      if (definitive(cause)) this.setPending(null);
      throw cause;
    }
  }
}
