export type CreatorFriendMessageAttempt = {
  profileId: string;
  threadId: string;
  messageId: string;
  body: string;
};

const definitiveCodes = new Set(["22023", "23505", "42501", "28000", "54000"]);
function definitive(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" && definitiveCodes.has(cause.code);
}

export class CreatorFriendMessageSession {
  private pending: CreatorFriendMessageAttempt | null = null;
  private sending = false;
  private readonly send: (attempt: CreatorFriendMessageAttempt) => Promise<string>;
  private readonly confirm: (attempt: CreatorFriendMessageAttempt) => Promise<boolean>;
  private readonly makeMessageId: () => string;
  private readonly onPendingChange: (attempt: CreatorFriendMessageAttempt | null) => void;

  constructor(
    send: (attempt: CreatorFriendMessageAttempt) => Promise<string>,
    confirm: (attempt: CreatorFriendMessageAttempt) => Promise<boolean>,
    makeMessageId: () => string = () => crypto.randomUUID(),
    onPendingChange: (attempt: CreatorFriendMessageAttempt | null) => void = () => {},
  ) {
    this.send = send;
    this.confirm = confirm;
    this.makeMessageId = makeMessageId;
    this.onPendingChange = onPendingChange;
  }

  get pendingAttempt(): CreatorFriendMessageAttempt | null { return this.pending; }

  restorePending(attempt: CreatorFriendMessageAttempt): void {
    if (this.pending?.profileId === attempt.profileId
        && this.pending.threadId === attempt.threadId
        && this.pending.messageId === attempt.messageId
        && this.pending.body === attempt.body) return;
    if (this.pending || this.sending || !isUuid(attempt.profileId)
        || !isUuid(attempt.threadId) || !isUuid(attempt.messageId)
        || !attempt.body || attempt.body.trim() !== attempt.body
        || Array.from(attempt.body).length > 4000) {
      throw new Error("Invalid saved friend message attempt.");
    }
    this.pending = { ...attempt };
  }

  private setPending(attempt: CreatorFriendMessageAttempt | null): void {
    this.pending = attempt;
    try { this.onPendingChange(attempt); } catch { /* In-memory retry remains available. */ }
  }

  async sendNew(profileId: string, threadId: string, body: string): Promise<string> {
    if (this.pending || this.sending) throw new Error("Resolve the previous message first.");
    const trimmed = body.trim();
    if (!trimmed || Array.from(body).length > 4000) {
      throw new Error("Write a message of 1–4000 characters.");
    }
    this.setPending({ profileId, threadId, messageId: this.makeMessageId(), body: trimmed });
    this.sending = true;
    try { return await this.dispatch(); }
    finally { this.sending = false; }
  }

  async retryPending(): Promise<string> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no friend message to retry.");
    if (this.sending) throw new Error("A message is already in progress.");
    this.sending = true;
    try {
      return await this.confirmAttempt(attempt) ?? await this.dispatch();
    } finally { this.sending = false; }
  }

  private async confirmAttempt(attempt: CreatorFriendMessageAttempt): Promise<string | null> {
    try {
      if (!await this.confirm(attempt)) return null;
      this.setPending(null);
      return attempt.messageId;
    } catch (cause) {
      if (definitive(cause)) {
        this.setPending(null);
        throw cause;
      }
      return null;
    }
  }

  private async dispatch(): Promise<string> {
    const attempt = this.pending;
    if (!attempt) throw new Error("There is no friend message to send.");
    try {
      const id = await this.send(attempt);
      if (id.toLowerCase() !== attempt.messageId.toLowerCase()) {
        throw new Error("The message was not confirmed by the server.");
      }
      this.setPending(null);
      return id;
    } catch (cause) {
      if (definitive(cause)) {
        this.setPending(null);
        throw cause;
      }
      const confirmed = await this.confirmAttempt(attempt);
      if (confirmed) return confirmed;
      throw cause;
    }
  }
}

function isUuid(value: string): boolean {
  return /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(value);
}
