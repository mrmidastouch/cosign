import type { ApplicationState, CreatorApplicationStatus } from "./supabase/applications";

export type ApplicationWithdrawalAttempt = {
  applicationId: string;
  campaignVersion: number;
  expectedState: "submitted" | "under_review";
  requestId: string;
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const definitiveCodes = new Set(["22023", "23505", "23514", "42501", "P0001", "28000"]);

function isAttempt(value: unknown): value is ApplicationWithdrawalAttempt {
  if (value === null || typeof value !== "object" || Array.isArray(value)) return false;
  const attempt = value as Partial<ApplicationWithdrawalAttempt>;
  return typeof attempt.applicationId === "string" && uuid.test(attempt.applicationId)
    && Number.isSafeInteger(attempt.campaignVersion)
    && Number(attempt.campaignVersion) > 0
    && (attempt.expectedState === "submitted" || attempt.expectedState === "under_review")
    && typeof attempt.requestId === "string" && uuid.test(attempt.requestId);
}

function isDefinitiveRejection(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

/** Keep the complete state precondition and request key until withdrawal is confirmed. */
export class CampaignApplicationWithdrawalSession {
  private pending: ApplicationWithdrawalAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: ApplicationWithdrawalAttempt) => Promise<ApplicationState>;
  private readonly makeRequestId: () => string;
  private readonly onPendingChange: (attempt: ApplicationWithdrawalAttempt | null) => void;

  constructor(
    send: (attempt: ApplicationWithdrawalAttempt) => Promise<ApplicationState>,
    makeRequestId: () => string = () => crypto.randomUUID(),
    onPendingChange: (attempt: ApplicationWithdrawalAttempt | null) => void = () => {},
  ) {
    this.send = send;
    this.makeRequestId = makeRequestId;
    this.onPendingChange = onPendingChange;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

  confirmPendingFromStatus(status: CreatorApplicationStatus): boolean {
    if (this.sending || !this.pending || status.application_state !== "withdrawn_by_creator"
        || status.application_id.toLowerCase() !== this.pending.applicationId) return false;
    this.pending = null;
    this.onPendingChange(null);
    return true;
  }

  restorePending(
    value: unknown, applicationId: string, campaignVersion: number,
  ): boolean {
    if (this.pending || this.sending || !uuid.test(applicationId)
        || !Number.isSafeInteger(campaignVersion) || campaignVersion < 1
        || !isAttempt(value)) return false;
    if (value.applicationId.toLowerCase() !== applicationId.toLowerCase()
        || value.campaignVersion !== campaignVersion) return false;
    this.pending = {
      ...value,
      applicationId: value.applicationId.toLowerCase(),
      requestId: value.requestId.toLowerCase(),
    };
    return true;
  }

  async withdraw(input: Omit<ApplicationWithdrawalAttempt, "requestId">): Promise<ApplicationState> {
    if (this.pending || this.sending) throw new Error("Resolve the previous withdrawal first.");
    if (!uuid.test(input.applicationId) || !Number.isSafeInteger(input.campaignVersion)
        || input.campaignVersion < 1
        || (input.expectedState !== "submitted" && input.expectedState !== "under_review")) {
      throw new Error("The application is no longer eligible for withdrawal.");
    }
    this.pending = { ...input, applicationId: input.applicationId.toLowerCase(),
      requestId: this.makeRequestId().toLowerCase() };
    this.onPendingChange(this.copyAttempt(this.pending));
    return this.dispatchPending();
  }

  async retryPending(): Promise<ApplicationState> {
    if (!this.pending) throw new Error("There is no withdrawal to retry.");
    if (this.sending) throw new Error("Application withdrawal is already in progress.");
    return this.dispatchPending();
  }

  private async dispatchPending(): Promise<ApplicationState> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no application to withdraw.");
    this.sending = true;
    try {
      const state = await this.send(this.copyAttempt(attempt));
      if (state !== "withdrawn_by_creator") {
        throw new Error("The withdrawal was not confirmed by the server.");
      }
      this.pending = null;
      this.onPendingChange(null);
      return state;
    } catch (cause) {
      if (isDefinitiveRejection(cause)) {
        this.pending = null;
        this.onPendingChange(null);
      }
      throw cause;
    } finally {
      this.sending = false;
    }
  }

  private copyAttempt(attempt: ApplicationWithdrawalAttempt): ApplicationWithdrawalAttempt {
    return { ...attempt };
  }
}
