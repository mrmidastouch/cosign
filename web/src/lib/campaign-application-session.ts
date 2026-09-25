import type { SubmitCampaignApplicationInput } from "./supabase/applications";

export type ApplicationAttempt = SubmitCampaignApplicationInput;

const definitiveCodes = new Set(["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]);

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
  private readonly readReceipt: (campaignId: string, version: number) => Promise<string | null>;
  private readonly makeRequestId: () => string;

  constructor(
    send: (attempt: ApplicationAttempt) => Promise<string>,
    readReceipt: (campaignId: string, version: number) => Promise<string | null>,
    makeRequestId: () => string = () => crypto.randomUUID(),
  ) {
    this.send = send;
    this.readReceipt = readReceipt;
    this.makeRequestId = makeRequestId;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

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
    this.sending = true;
    try { return await this.dispatchPending(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<string> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no application to retry.");
    if (this.sending) throw new Error("Application submission is already in progress.");
    this.sending = true;
    try {
      await this.readReceipt(attempt.campaignId, attempt.expectedPublishedVersion);
      return await this.dispatchPending();
    } finally { this.sending = false; }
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
      return applicationId;
    } catch (cause) {
      if (isDefinitiveRejection(cause)) this.pending = null;
      throw cause;
    }
  }
}
