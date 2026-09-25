import type { ApplicationState } from "./supabase/applications";

export type ApplicationPassAttempt = {
  applicationId: string;
  expectedState: "submitted" | "under_review";
  requestId: string;
};

const definitiveCodes = new Set(["22023", "23505", "42501", "P0001", "28000"]);

function definitive(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause &&
    typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

// A lost response keeps the exact application, expected state, and request
// key. Reading state alone cannot prove which Brand member made the decision.
export class ApplicationPassSession {
  private pending: ApplicationPassAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: ApplicationPassAttempt) => Promise<"passed">;
  private readonly read: () => Promise<ApplicationState | null>;
  private readonly makeRequestId: () => string;

  constructor(
    send: (attempt: ApplicationPassAttempt) => Promise<"passed">,
    read: () => Promise<ApplicationState | null>,
    makeRequestId: () => string = () => crypto.randomUUID(),
  ) {
    this.send = send;
    this.read = read;
    this.makeRequestId = makeRequestId;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

  async pass(applicationId: string, expectedState: ApplicationPassAttempt["expectedState"]): Promise<"passed"> {
    if (this.pending || this.sending) throw new Error("Resolve the previous decision first.");
    this.pending = { applicationId, expectedState, requestId: this.makeRequestId() };
    this.sending = true;
    try { return await this.dispatch(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<"passed"> {
    if (!this.pending) throw new Error("There is no decision to retry.");
    if (this.sending) throw new Error("A decision is already in progress.");
    this.sending = true;
    try {
      await this.read();
      return await this.dispatch();
    } finally { this.sending = false; }
  }

  private async dispatch(): Promise<"passed"> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no decision to send.");
    try {
      const state = await this.send(attempt);
      if (state !== "passed") throw new Error("The Pass decision was not confirmed by the server.");
      this.pending = null;
      return state;
    } catch (cause) {
      if (definitive(cause)) this.pending = null;
      throw cause;
    }
  }
}
