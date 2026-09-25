export type DraftSaveStatus = "saved" | "unsaved" | "saving" | "error";

// Serializes revision-checked saves so edits made during a request cannot be
// overwritten by an older response. Failed input remains queued for retry.
export class DraftAutosave<Draft extends { revision: number }, Fields> {
  private draft: Draft;
  private fields: Fields;
  private version = 0;
  private savedVersion = 0;
  private inFlight: Promise<Draft> | null = null;
  private timer: ReturnType<typeof setTimeout> | null = null;
  private disposed = false;
  private readonly save: (draft: Draft, fields: Fields) => Promise<Draft>;
  private readonly onStatus: (status: DraftSaveStatus) => void;

  constructor(
    draft: Draft,
    fields: Fields,
    save: (draft: Draft, fields: Fields) => Promise<Draft>,
    onStatus: (status: DraftSaveStatus) => void,
  ) {
    this.draft = draft;
    this.fields = fields;
    this.save = save;
    this.onStatus = onStatus;
  }

  update(fields: Fields, delayMs = 700): void {
    if (this.disposed) return;
    this.fields = fields;
    this.version += 1;
    this.report("unsaved");
    if (this.timer) clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      this.timer = null;
      void this.flush().catch(() => {});
    }, delayMs);
  }

  async flush(): Promise<Draft> {
    if (this.timer) {
      clearTimeout(this.timer);
      this.timer = null;
    }
    if (this.inFlight) {
      await this.inFlight;
      return this.flush();
    }
    if (this.savedVersion === this.version) return this.draft;

    const work = this.drain();
    this.inFlight = work;
    try {
      return await work;
    } finally {
      if (this.inFlight === work) this.inFlight = null;
    }
  }

  currentDraft(): Draft { return this.draft; }

  dispose(): void {
    this.disposed = true;
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
  }

  private async drain(): Promise<Draft> {
    while (this.savedVersion < this.version) {
      const version = this.version;
      const fields = this.fields;
      this.report("saving");
      try {
        this.draft = await this.save(this.draft, fields);
        this.savedVersion = version;
        this.report(this.savedVersion === this.version ? "saved" : "unsaved");
      } catch (error) {
        this.report("error");
        throw error;
      }
    }
    return this.draft;
  }

  private report(status: DraftSaveStatus): void {
    if (!this.disposed) this.onStatus(status);
  }
}
