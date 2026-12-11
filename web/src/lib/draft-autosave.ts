export type DraftSaveStatus = "saved" | "unsaved" | "saving" | "error" | "conflict";

// Serializes revision-checked saves, preserving edits made during a request
// and recovering from a newer draft revision without discarding local input.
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
  private previousInputFields: Fields;
  private readonly editedFields = new Set<string>();
  private readonly reload?: (draft: Draft) => Promise<Draft | null>;

  constructor(
    draft: Draft,
    fields: Fields,
    save: (draft: Draft, fields: Fields) => Promise<Draft>,
    onStatus: (status: DraftSaveStatus) => void,
    reload?: (draft: Draft) => Promise<Draft | null>,
  ) {
    this.draft = draft;
    this.fields = fields;
    this.previousInputFields = fields;
    this.save = save;
    this.onStatus = onStatus;
    this.reload = reload;
  }

  update(fields: Fields, delayMs = 700): void {
    if (this.disposed) return;
    this.rememberEdits(fields);
    this.fields = this.rebase(fields, this.draft);
    this.version += 1;
    if (this.status !== "conflict") this.report("unsaved");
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
    if (this.status === "conflict") {
      throw new Error("This draft changed elsewhere. Apply your changes to the latest version first.");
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
  currentFields(): Fields { return this.fields; }

  async applyChangesToLatestDraft(): Promise<Draft> {
    if (this.inFlight) {
      await this.inFlight.catch(() => {});
    }
    if (this.status !== "conflict") return this.flush();
    this.fields = this.rebase(this.fields, this.draft);
    this.report("unsaved");
    return this.flush();
  }

  dispose(): void {
    this.disposed = true;
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
  }

  private async drain(): Promise<Draft> {
    while (this.savedVersion < this.version) {
      const version = this.version;
      const fields = this.fields;
      const baseDraft = this.draft;
      this.report("saving");
      try {
        this.draft = await this.save(this.draft, fields);
        this.savedVersion = version;
        this.report(this.savedVersion === this.version ? "saved" : "unsaved");
      } catch (error) {
        if (this.reload) {
          const latest = await this.reload(baseDraft).catch(() => null);
          if (latest && this.isSameDraft(baseDraft, latest)
              && latest.revision > baseDraft.revision) {
            this.draft = latest;
            this.fields = this.rebase(this.fields, latest);
            if (this.matches(latest, fields)) {
              this.savedVersion = version;
              this.report(this.savedVersion === this.version ? "saved" : "unsaved");
              continue;
            }
            this.report("conflict");
            throw new Error("This draft changed elsewhere. Apply your changes to the latest version first.");
          }
        }
        this.report("error");
        throw error;
      }
    }
    return this.draft;
  }

  private report(status: DraftSaveStatus): void {
    this.status = status;
    if (!this.disposed) this.onStatus(status);
  }

  private status: DraftSaveStatus = "saved";

  private rebase(fields: Fields, latest: Draft): Fields {
    const current = fields as Record<string, unknown>;
    const latestValues = latest as Record<string, unknown>;
    const rebased = { ...current };
    for (const key of Object.keys(current)) {
      if (key === "current_screen") continue;
      if (!this.editedFields.has(key)) {
        if (Object.hasOwn(latestValues, key)) rebased[key] = latestValues[key];
      }
    }
    return rebased as Fields;
  }

  private rememberEdits(fields: Fields): void {
    const current = fields as Record<string, unknown>;
    const previous = this.previousInputFields as Record<string, unknown>;
    for (const key of Object.keys(current)) {
      if (key !== "current_screen" && !this.sameValue(current[key], previous[key])) {
        this.editedFields.add(key);
      }
    }
    this.previousInputFields = fields;
  }

  private matches(draft: Draft, fields: Fields): boolean {
    const latestValues = draft as Record<string, unknown>;
    return Object.entries(fields as Record<string, unknown>).every(([key, value]) =>
      this.sameValue(latestValues[key], value));
  }

  private isSameDraft(previous: Draft, latest: Draft): boolean {
    const previousProfileId = (previous as Record<string, unknown>).profile_id;
    const latestProfileId = (latest as Record<string, unknown>).profile_id;
    if (typeof previousProfileId !== "string" && typeof latestProfileId !== "string") return true;
    return previousProfileId === latestProfileId;
  }

  private sameValue(left: unknown, right: unknown): boolean {
    return JSON.stringify(left) === JSON.stringify(right);
  }
}
