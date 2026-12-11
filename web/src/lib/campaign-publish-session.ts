export type PublishAttempt = { expectedVersion: number; requestId: string };
export type PublicationStatus = { state: string; publishedVersion: number | null } | null;

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function isPublishAttempt(value: unknown): value is PublishAttempt {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const attempt = value as Partial<PublishAttempt>;
  return Number.isSafeInteger(attempt.expectedVersion) && Number(attempt.expectedVersion) > 0
    && typeof attempt.requestId === "string" && uuid.test(attempt.requestId);
}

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
  private readonly onPendingChange: (attempt: PublishAttempt | null, clearedRequestId?: string) => void;

  constructor(
    send: (attempt: PublishAttempt) => Promise<number>,
    read: () => Promise<PublicationStatus>,
    makeRequestId: () => string = () => crypto.randomUUID(),
    onPendingChange: (attempt: PublishAttempt | null, clearedRequestId?: string) => void = () => {},
  ) {
    this.send = send;
    this.read = read;
    this.makeRequestId = makeRequestId;
    this.onPendingChange = onPendingChange;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

  restorePending(value: unknown): boolean {
    if (this.sending || !isPublishAttempt(value)) return false;
    if (this.pending) {
      return this.pending.expectedVersion === value.expectedVersion
        && this.pending.requestId === value.requestId.toLowerCase();
    }
    this.pending = {
      expectedVersion: value.expectedVersion,
      requestId: value.requestId.toLowerCase(),
    };
    return true;
  }

  async publish(expectedVersion: number): Promise<number> {
    if (this.pending || this.sending) throw new Error("Resolve the previous publication first.");
    if (!Number.isInteger(expectedVersion) || expectedVersion < 1) {
      throw new Error("Campaign version is invalid.");
    }
    const attempt = { expectedVersion, requestId: this.makeRequestId().toLowerCase() };
    // Persist before making the consequential server call. If browser storage
    // is unavailable, fail closed so a reload cannot lose the exact retry key.
    this.onPendingChange({ ...attempt });
    this.pending = attempt;
    this.sending = true;
    try { return await this.dispatchPending(); }
    finally { this.sending = false; }
  }

  async retryPending(reconcile?: (confirmedVersion: number) => Promise<void>): Promise<number> {
    if (!this.pending) throw new Error("There is no campaign publication to retry.");
    if (this.sending) throw new Error("Campaign publication is already in progress.");
    this.sending = true;
    try {
      await this.read();
      return await this.dispatchPending(reconcile);
    } finally { this.sending = false; }
  }

  private async dispatchPending(reconcile?: (confirmedVersion: number) => Promise<void>): Promise<number> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no campaign publication to send.");
    let confirmed: number;
    try {
      confirmed = await this.send(attempt);
    } catch (cause) {
      if (isDefinitiveRejection(cause)) this.clearPending(attempt.requestId);
      throw cause;
    }
    if (confirmed !== attempt.expectedVersion) {
      throw new Error("Campaign publication returned an unexpected version.");
    }
    // The receipt proves that this version was published. A later transition
    // can already have changed the listing, so keep the key until read-back.
    await reconcile?.(confirmed);
    this.clearPending(attempt.requestId);
    return confirmed;
  }

  private clearPending(requestId: string): void {
    this.pending = null;
    try { this.onPendingChange(null, requestId); } catch { /* a stale exact key is safe to retry */ }
  }
}
