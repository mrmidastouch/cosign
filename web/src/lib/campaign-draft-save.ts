// A campaign save sends one complete editor snapshot. If the response is lost,
// the exact payload and request UUID remain pinned until an identical retry
// confirms it or the server definitively rejects it.
export type CampaignSaveAttempt<T> = {
  input: T;
  expectedVersion: number;
  requestId: string;
};

export type CampaignSaveResult<T> = {
  version: number;
  savedInput: T;
};

type SendSave<T> = (attempt: CampaignSaveAttempt<T>) => Promise<number>;

const definitiveSqlCodes = new Set([
  "22023", // invalid field values
  "23505", // idempotency key reused with different input
  "23514", // table constraint
  "42501", // access lost
  "55000", // campaign state no longer editable
  "40001", // the saved version is stale and must be reloaded
  "P0001", // stale version
  "28000", // session no longer authenticated
]);

function isDefinitiveRejection(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null &&
    "code" in cause && typeof cause.code === "string" &&
    definitiveSqlCodes.has(cause.code);
}

export type CampaignCreateAttempt<T> = { input: T; requestId: string };

export class CampaignDraftCreateSession<T> {
  private pending: CampaignCreateAttempt<T> | null = null;
  private sending = false;
  private readonly send: (attempt: CampaignCreateAttempt<T>) => Promise<string>;
  private readonly makeRequestId: () => string;

  constructor(
    send: (attempt: CampaignCreateAttempt<T>) => Promise<string>,
    makeRequestId: () => string = () => crypto.randomUUID(),
  ) { this.send = send; this.makeRequestId = makeRequestId; }

  get hasPendingResult(): boolean { return this.pending !== null; }

  async create(input: T): Promise<string> {
    if (this.pending || this.sending) throw new Error("Resolve the previous campaign creation first.");
    this.pending = { input: structuredClone(input), requestId: this.makeRequestId() };
    return this.sendPending();
  }

  async retryPending(): Promise<string> {
    if (!this.pending) throw new Error("There is no campaign creation to retry.");
    if (this.sending) throw new Error("Campaign creation is already in progress.");
    return this.sendPending();
  }

  private async sendPending(): Promise<string> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no campaign creation to send.");
    this.sending = true;
    try {
      const id = await this.send(attempt);
      if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(id)) {
        throw new Error("Campaign creation returned an invalid ID.");
      }
      this.pending = null;
      return id;
    } catch (cause) {
      if (isDefinitiveRejection(cause)) this.pending = null;
      throw cause;
    } finally { this.sending = false; }
  }
}

export class CampaignDraftSaveSession<T> {
  private version: number;
  private pending: CampaignSaveAttempt<T> | null = null;
  private saving = false;
  private readonly send: SendSave<T>;
  private readonly makeRequestId: () => string;
  private readonly onPendingChange?: (attempt: CampaignSaveAttempt<T>, pending: boolean) => void;

  constructor(
    initialVersion: number,
    send: SendSave<T>,
    makeRequestId: () => string = () => crypto.randomUUID(),
    onPendingChange?: (attempt: CampaignSaveAttempt<T>, pending: boolean) => void,
  ) {
    if (!Number.isInteger(initialVersion) || initialVersion < 1) {
      throw new Error("Campaign version is invalid.");
    }
    this.version = initialVersion;
    this.send = send;
    this.makeRequestId = makeRequestId;
    this.onPendingChange = onPendingChange;
  }

  get confirmedVersion(): number { return this.version; }
  get hasPendingResult(): boolean { return this.pending !== null; }
  get isSaving(): boolean { return this.saving; }

  restorePending(attempt: CampaignSaveAttempt<T>): void {
    if (!this.pending) this.pending = structuredClone(attempt);
  }

  syncConfirmedVersion(version: number): void {
    if (this.saving || this.pending || !Number.isSafeInteger(version) || version < this.version) {
      throw new Error("Campaign version cannot be updated while a save is unresolved.");
    }
    this.version = version;
  }

  async save(input: T, requestId?: string): Promise<CampaignSaveResult<T>> {
    if (this.pending) {
      throw new Error("Resolve the previous campaign save before saving new changes.");
    }
    if (this.saving) throw new Error("Campaign save is already in progress.");
    this.pending = {
      input: structuredClone(input),
      expectedVersion: this.version,
      requestId: requestId ?? this.makeRequestId(),
    };
    this.onPendingChange?.(this.pending, true);
    return this.sendPending();
  }

  async retryPending(
    reconcile?: (receipt: CampaignSaveResult<T>) => Promise<number>,
  ): Promise<CampaignSaveResult<T>> {
    if (!this.pending) throw new Error("There is no campaign save to retry.");
    if (this.saving) throw new Error("Campaign save is already in progress.");
    return this.sendPending(reconcile);
  }

  private async sendPending(
    reconcile?: (receipt: CampaignSaveResult<T>) => Promise<number>,
  ): Promise<CampaignSaveResult<T>> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no campaign save to send.");
    this.saving = true;
    try {
      let confirmedVersion: number;
      try {
        confirmedVersion = await this.send(attempt);
      } catch (cause) {
        if (isDefinitiveRejection(cause)) this.clearPending(attempt);
        throw cause;
      }
      if (confirmedVersion !== attempt.expectedVersion + 1) {
        throw new Error("Campaign save returned an unexpected version.");
      }
      const receipt = { version: confirmedVersion, savedInput: attempt.input };
      // A confirmed receipt can be older than the version the editor opened.
      // Keep the exact attempt pinned if the latest draft cannot be read.
      const currentVersion = reconcile ? await reconcile(receipt) : confirmedVersion;
      if (!Number.isSafeInteger(currentVersion) || currentVersion < Math.max(this.version, confirmedVersion)) {
        throw new Error("The latest campaign version could not be determined.");
      }
      this.version = currentVersion;
      this.clearPending(attempt);
      return receipt;
    } finally {
      this.saving = false;
    }
  }

  private clearPending(attempt: CampaignSaveAttempt<T>): void {
    this.pending = null;
    this.onPendingChange?.(attempt, false);
  }
}
