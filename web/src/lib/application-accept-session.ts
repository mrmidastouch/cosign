import type { ApplicationState } from "./supabase/applications";

export type ApplicationAcceptAttempt = {
  applicationId: string;
  expectedState: "submitted" | "under_review";
  requestId: string;
};

const definitiveCodes = new Set(["22023", "23505", "42501", "P0001", "28000", "55000"]);

function definitive(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause &&
    typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

// State alone cannot prove this Brand member's Accept. A lost response keeps
// the same request key so the server returns the original deal ID on retry.
export class ApplicationAcceptSession {
  private pending: ApplicationAcceptAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: ApplicationAcceptAttempt) => Promise<string>;
  private readonly read: () => Promise<ApplicationState | null>;
  private readonly makeRequestId: () => string;

  constructor(
    send: (attempt: ApplicationAcceptAttempt) => Promise<string>,
    read: () => Promise<ApplicationState | null>,
    makeRequestId: () => string = () => crypto.randomUUID(),
  ) {
    this.send = send;
    this.read = read;
    this.makeRequestId = makeRequestId;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

  async accept(applicationId: string,
    expectedState: ApplicationAcceptAttempt["expectedState"]): Promise<string> {
    if (this.pending || this.sending) throw new Error("Resolve the previous decision first.");
    this.pending = { applicationId, expectedState, requestId: this.makeRequestId() };
    this.sending = true;
    try { return await this.dispatch(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<string> {
    if (!this.pending) throw new Error("There is no decision to retry.");
    if (this.sending) throw new Error("A decision is already in progress.");
    this.sending = true;
    try {
      await this.read();
      return await this.dispatch();
    } finally { this.sending = false; }
  }

  private async dispatch(): Promise<string> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no decision to send.");
    try {
      const dealId = await this.send(attempt);
      if (!dealId) throw new Error("The Accept decision was not confirmed by the server.");
      this.pending = null;
      return dealId;
    } catch (cause) {
      if (definitive(cause)) this.pending = null;
      throw cause;
    }
  }
}
