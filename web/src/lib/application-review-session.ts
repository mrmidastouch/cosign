import type { ApplicationState } from "./supabase/applications";

export type ApplicationReviewAttempt = {
  applicationId: string;
  brandWorkspaceId: string;
  campaignVersion: number;
  expectedState: "submitted";
  requestId: string;
};

const definitiveCodes = new Set(["22023", "23505", "42501", "P0001", "28000"]);

function definitive(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

// A lost response keeps the same application, workspace, version, and request
// key so the server can confirm the original transition without duplicating it.
export class ApplicationReviewSession {
  private pending: ApplicationReviewAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: ApplicationReviewAttempt) => Promise<"under_review">;
  private readonly read: () => Promise<ApplicationState | null>;
  private readonly makeRequestId: () => string;

  constructor(
    send: (attempt: ApplicationReviewAttempt) => Promise<"under_review">,
    read: () => Promise<ApplicationState | null>,
    makeRequestId: () => string = () => crypto.randomUUID(),
  ) {
    this.send = send;
    this.read = read;
    this.makeRequestId = makeRequestId;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

  async markUnderReview(applicationId: string, brandWorkspaceId: string,
    campaignVersion: number): Promise<"under_review"> {
    if (this.pending || this.sending) throw new Error("Resolve the previous review update first.");
    this.pending = {
      applicationId, brandWorkspaceId, campaignVersion,
      expectedState: "submitted", requestId: this.makeRequestId(),
    };
    this.sending = true;
    try { return await this.dispatch(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<"under_review"> {
    if (!this.pending) throw new Error("There is no review update to retry.");
    if (this.sending) throw new Error("A review update is already in progress.");
    this.sending = true;
    try {
      await this.read();
      return await this.dispatch();
    } finally { this.sending = false; }
  }

  private async dispatch(): Promise<"under_review"> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no review update to send.");
    try {
      const state = await this.send(attempt);
      if (state !== "under_review") {
        throw new Error("The review update was not confirmed by the server.");
      }
      this.pending = null;
      return state;
    } catch (cause) {
      if (definitive(cause)) this.pending = null;
      throw cause;
    }
  }
}
