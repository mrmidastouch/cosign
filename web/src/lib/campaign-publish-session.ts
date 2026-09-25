export type PublishAttempt = { expectedVersion: number; requestId: string };
export type PublicationStatus = { state: string; publishedVersion: number | null } | null;

const definitiveCodes = new Set(["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]);

function isDefinitiveRejection(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause &&
    typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

// A publication is a consequential transition. A lost response keeps one
// request UUID pinned; retry first reads authoritative state, then resends the
// same RPC to prove that this request (rather than another actor) committed.
export class CampaignPublishSession {
  private pending: PublishAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: PublishAttempt) => Promise<number>;
  private readonly read: () => Promise<PublicationStatus>;
  private readonly makeRequestId: () => string;

  constructor(
    send: (attempt: PublishAttempt) => Promise<number>,
    read: () => Promise<PublicationStatus>,
    makeRequestId: () => string = () => crypto.randomUUID(),
  ) {
    this.send = send;
    this.read = read;
    this.makeRequestId = makeRequestId;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

  async publish(expectedVersion: number): Promise<number> {
    if (this.pending || this.sending) throw new Error("Resolve the previous publication first.");
    if (!Number.isInteger(expectedVersion) || expectedVersion < 1) {
      throw new Error("Campaign version is invalid.");
    }
    this.pending = { expectedVersion, requestId: this.makeRequestId() };
    this.sending = true;
    try { return await this.dispatchPending(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<number> {
    if (!this.pending) throw new Error("There is no campaign publication to retry.");
    if (this.sending) throw new Error("Campaign publication is already in progress.");
    this.sending = true;
    try {
      await this.read();
      return await this.dispatchPending();
    } finally { this.sending = false; }
  }

  private async dispatchPending(): Promise<number> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no campaign publication to send.");
    try {
      const confirmed = await this.send(attempt);
      if (confirmed !== attempt.expectedVersion) {
        throw new Error("Campaign publication returned an unexpected version.");
      }
      this.pending = null;
      return confirmed;
    } catch (cause) {
      if (isDefinitiveRejection(cause)) this.pending = null;
      throw cause;
    }
  }
}
