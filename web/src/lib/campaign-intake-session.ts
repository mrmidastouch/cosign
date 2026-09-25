export type IntakeState = "open" | "paused";
export type IntakeAttempt = {
  expectedPublishedVersion: number;
  requestId: string;
} & (
  | { expectedIntake: "open"; nextIntake: "paused" }
  | { expectedIntake: "paused"; nextIntake: "open" }
);
export type OwnIntakeStatus = {
  state: string;
  publishedVersion: number | null;
  intake: "open" | "paused" | "closed";
} | null;

const definitiveCodes = new Set(["22023", "23505", "23514", "42501", "55000", "P0001", "28000"]);

function definitive(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause &&
    typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

// Intake is independent of active deals. A lost response keeps the exact
// transition and request key until its RPC confirms it, even if a read shows
// the desired state (which another owner could have set).
export class CampaignIntakeSession {
  private pending: IntakeAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: IntakeAttempt) => Promise<IntakeState>;
  private readonly read: () => Promise<OwnIntakeStatus>;
  private readonly makeRequestId: () => string;

  constructor(
    send: (attempt: IntakeAttempt) => Promise<IntakeState>,
    read: () => Promise<OwnIntakeStatus>,
    makeRequestId: () => string = () => crypto.randomUUID(),
  ) {
    this.send = send;
    this.read = read;
    this.makeRequestId = makeRequestId;
  }

  get hasPendingResult(): boolean { return this.pending !== null; }

  async load(): Promise<OwnIntakeStatus> { return this.read(); }

  async transition(
    expectedPublishedVersion: number, expectedIntake: IntakeState,
  ): Promise<IntakeState> {
    if (this.pending || this.sending) throw new Error("Resolve the previous intake change first.");
    if (!Number.isInteger(expectedPublishedVersion) || expectedPublishedVersion < 1) {
      throw new Error("Published campaign version is unavailable.");
    }
    const requestId = this.makeRequestId();
    this.pending = expectedIntake === "open"
      ? { expectedPublishedVersion, expectedIntake: "open", nextIntake: "paused", requestId }
      : { expectedPublishedVersion, expectedIntake: "paused", nextIntake: "open", requestId };
    this.sending = true;
    try { return await this.dispatch(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<IntakeState> {
    if (!this.pending) throw new Error("There is no intake change to retry.");
    if (this.sending) throw new Error("An intake change is already in progress.");
    this.sending = true;
    try {
      await this.read();
      return await this.dispatch();
    } finally { this.sending = false; }
  }

  private async dispatch(): Promise<IntakeState> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no intake change to send.");
    try {
      const confirmed = await this.send(attempt);
      if (confirmed !== attempt.nextIntake) {
        throw new Error("The intake change was not confirmed by the server.");
      }
      this.pending = null;
      return confirmed;
    } catch (cause) {
      if (definitive(cause)) this.pending = null;
      throw cause;
    }
  }
}
