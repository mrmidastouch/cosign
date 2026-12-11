import type { SubmitCampaignApplicationInput } from "./supabase/applications";

export type ApplicationAttempt = SubmitCampaignApplicationInput;

const definitiveCodes = new Set(["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]);
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

function isApplicationAttempt(value: unknown): value is ApplicationAttempt {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const attempt = value as Partial<ApplicationAttempt>;
  return typeof attempt.campaignId === "string" && uuid.test(attempt.campaignId)
    && Number.isSafeInteger(attempt.expectedPublishedVersion)
    && Number(attempt.expectedPublishedVersion) > 0
    && Array.isArray(attempt.selectedConnectionIds)
    && attempt.selectedConnectionIds.length <= 10
    && attempt.selectedConnectionIds.every((id) => typeof id === "string" && uuid.test(id))
    && new Set(attempt.selectedConnectionIds).size === attempt.selectedConnectionIds.length
    && (attempt.pitch === null || (typeof attempt.pitch === "string"
      && attempt.pitch.length <= 1500 && attempt.pitch === attempt.pitch.trim()))
    && typeof attempt.requestId === "string" && uuid.test(attempt.requestId);
}

function isDefinitiveRejection(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause &&
    typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

// Keep the complete submission and UUID together until the server confirms
// this exact request. An own receipt alone could belong to another attempt.
export class CampaignApplicationSession {
  private pending: ApplicationAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: ApplicationAttempt) => Promise<string>;
  private readonly makeRequestId: () => string;
  private readonly onPendingChange: (attempt: ApplicationAttempt | null) => void;

  constructor(
    send: (attempt: ApplicationAttempt) => Promise<string>,
    makeRequestId: () => string = () => crypto.randomUUID(),
    onPendingChange: (attempt: ApplicationAttempt | null) => void = () => {},
  ) {
    this.send = send;
    this.makeRequestId = makeRequestId;
    this.onPendingChange = onPendingChange;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

  restorePending(
    value: unknown, campaignId: string, expectedPublishedVersion: number,
  ): boolean {
    if (this.pending || this.sending || !isApplicationAttempt(value)) return false;
    if (value.campaignId.toLowerCase() !== campaignId.toLowerCase()
        || value.expectedPublishedVersion !== expectedPublishedVersion) return false;
    this.pending = {
      ...value,
      campaignId: value.campaignId.toLowerCase(),
      selectedConnectionIds: [...value.selectedConnectionIds].map((id) => id.toLowerCase()),
      requestId: value.requestId.toLowerCase(),
    };
    return true;
  }

  async submit(input: Omit<ApplicationAttempt, "requestId">): Promise<string> {
    if (this.pending || this.sending) throw new Error("Resolve the previous application first.");
    if (!Number.isInteger(input.expectedPublishedVersion) || input.expectedPublishedVersion < 1
      || input.selectedConnectionIds.length > 10
      || new Set(input.selectedConnectionIds).size !== input.selectedConnectionIds.length
      || (input.pitch?.length ?? 0) > 1500) {
      throw new Error("Check the selected accounts and pitch before applying.");
    }
    this.pending = {
      campaignId: input.campaignId,
      expectedPublishedVersion: input.expectedPublishedVersion,
      selectedConnectionIds: [...input.selectedConnectionIds],
      pitch: input.pitch?.trim() || null,
      requestId: this.makeRequestId(),
    };
    this.onPendingChange(this.copyAttempt(this.pending));
    this.sending = true;
    try { return await this.dispatchPending(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<string> {
    if (!this.pending) throw new Error("There is no application to retry.");
    if (this.sending) throw new Error("Application submission is already in progress.");
    this.sending = true;
    try { return await this.dispatchPending(); }
    finally { this.sending = false; }
  }

  private async dispatchPending(): Promise<string> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no application to send.");
    try {
      const applicationId = await this.send(attempt);
      if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(applicationId)) {
        throw new Error("The application receipt was not confirmed by the server.");
      }
      this.pending = null;
      this.onPendingChange(null);
      return applicationId;
    } catch (cause) {
      if (isDefinitiveRejection(cause)) {
        this.pending = null;
        this.onPendingChange(null);
      }
      throw cause;
    }
  }

  private copyAttempt(attempt: ApplicationAttempt): ApplicationAttempt {
    return { ...attempt, selectedConnectionIds: [...attempt.selectedConnectionIds] };
  }
}
