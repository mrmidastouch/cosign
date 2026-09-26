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

  constructor(
    initialVersion: number,
    send: SendSave<T>,
    makeRequestId: () => string = () => crypto.randomUUID(),
  ) {
    if (!Number.isInteger(initialVersion) || initialVersion < 1) {
      throw new Error("Campaign version is invalid.");
    }
    this.version = initialVersion;
    this.send = send;
    this.makeRequestId = makeRequestId;
  }

  get confirmedVersion(): number { return this.version; }
  get hasPendingResult(): boolean { return this.pending !== null; }
  get isSaving(): boolean { return this.saving; }

  async save(input: T): Promise<CampaignSaveResult<T>> {
    if (this.pending) {
      throw new Error("Resolve the previous campaign save before saving new changes.");
    }
    if (this.saving) throw new Error("Campaign save is already in progress.");
    this.pending = {
      input: structuredClone(input),
      expectedVersion: this.version,
      requestId: this.makeRequestId(),
    };
    return this.sendPending();
  }

  async retryPending(): Promise<CampaignSaveResult<T>> {
    if (!this.pending) throw new Error("There is no campaign save to retry.");
    if (this.saving) throw new Error("Campaign save is already in progress.");
    return this.sendPending();
  }

  private async sendPending(): Promise<CampaignSaveResult<T>> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no campaign save to send.");
    this.saving = true;
    try {
      const confirmedVersion = await this.send(attempt);
      if (confirmedVersion !== attempt.expectedVersion + 1) {
        throw new Error("Campaign save returned an unexpected version.");
      }
      this.version = confirmedVersion;
      this.pending = null;
      return { version: confirmedVersion, savedInput: attempt.input };
    } catch (cause) {
      if (isDefinitiveRejection(cause)) this.pending = null;
      throw cause;
    } finally {
      this.saving = false;
    }
  }
}
