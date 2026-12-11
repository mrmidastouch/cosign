export type DealConversationOwnerRead = {
  ownerId: string;
  generation: number;
};

function normalizeOwner(ownerId: string | null | undefined): string | null | undefined {
  return ownerId === undefined ? undefined : ownerId?.trim().toLowerCase() || null;
}

/** Keeps a mounted private conversation tied to the account that opened it. */
export class DealConversationOwnerFence {
  private ownerId: string | null | undefined;
  private generation = 0;

  get currentOwnerId(): string | null | undefined {
    return this.ownerId;
  }

  setOwner(ownerId: string | null | undefined): boolean {
    const nextOwnerId = normalizeOwner(ownerId);
    if (nextOwnerId === this.ownerId) return false;
    this.ownerId = nextOwnerId;
    this.generation += 1;
    return true;
  }

  begin(expectedOwnerId: string): DealConversationOwnerRead | null {
    const expected = normalizeOwner(expectedOwnerId);
    if (!expected || this.ownerId !== expected) return null;
    return { ownerId: expected, generation: this.generation };
  }

  invalidateReads(): void {
    this.generation += 1;
  }

  isCurrent(read: DealConversationOwnerRead, expectedOwnerId: string): boolean {
    const expected = normalizeOwner(expectedOwnerId);
    return Boolean(expected && read.ownerId === expected
      && read.generation === this.generation && this.ownerId === expected);
  }
}
