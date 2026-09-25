import type { CampaignOutreachRequest } from "./supabase/campaign-outreach";

export type CampaignOutreachAttempt = CampaignOutreachRequest;

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const definitiveCodes = new Set(["22023", "23505", "42501", "28000", "55000"]);

function definitive(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

// A timeout keeps every ID and the original text so retrying reaches the same
// server receipt instead of creating a second deal or private thread.
export class CampaignOutreachSendSession {
  private pending: CampaignOutreachAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: CampaignOutreachAttempt) => Promise<string>;
  private readonly makeId: () => string;
  private readonly onPendingChange: (attempt: CampaignOutreachAttempt | null) => void;

  constructor(
    send: (attempt: CampaignOutreachAttempt) => Promise<string>,
    makeId: () => string = () => crypto.randomUUID(),
    onPendingChange: (attempt: CampaignOutreachAttempt | null) => void = () => {},
  ) {
    this.send = send;
    this.makeId = makeId;
    this.onPendingChange = onPendingChange;
  }

  get pendingAttempt(): CampaignOutreachAttempt | null { return this.pending; }

  restorePending(attempt: CampaignOutreachAttempt): void {
    const values = [attempt.workspaceId, attempt.campaignId,
      attempt.creatorProfileId, attempt.requestId, attempt.messageId];
    if (this.pending && JSON.stringify(this.pending) === JSON.stringify(attempt)) return;
    if (this.pending || this.sending || !values.every((value) => uuid.test(value))
        || !Number.isInteger(attempt.expectedVersion) || attempt.expectedVersion < 1
        || !attempt.message || attempt.message.trim() !== attempt.message
        || Array.from(attempt.message).length > 4000) {
      throw new Error("Invalid saved outreach attempt.");
    }
    this.pending = { ...attempt };
  }

  private setPending(attempt: CampaignOutreachAttempt | null): void {
    this.pending = attempt;
    try { this.onPendingChange(attempt); } catch { /* Keep the in-memory retry. */ }
  }

  async sendNew(request: Omit<CampaignOutreachRequest,
    "requestId" | "messageId">): Promise<string> {
    if (this.pending || this.sending) throw new Error("Resolve the previous outreach first.");
    const message = request.message.trim();
    if (!message || Array.from(message).length > 4000) {
      throw new Error("Write an initial message of 1–4000 characters.");
    }
    this.setPending({ ...request, message,
      requestId: this.makeId(), messageId: this.makeId() });
    this.sending = true;
    try { return await this.dispatch(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<string> {
    if (!this.pending) throw new Error("There is no outreach offer to retry.");
    if (this.sending) throw new Error("An outreach offer is already in progress.");
    this.sending = true;
    try { return await this.dispatch(); }
    finally { this.sending = false; }
  }

  private async dispatch(): Promise<string> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no outreach offer to send.");
    try {
      const dealId = await this.send(attempt);
      if (!uuid.test(dealId)) throw new Error("The server did not confirm the deal.");
      this.setPending(null);
      return dealId;
    } catch (cause) {
      if (definitive(cause)) this.setPending(null);
      throw cause;
    }
  }
}
