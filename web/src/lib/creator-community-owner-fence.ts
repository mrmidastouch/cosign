export type CreatorCommunityOwnerRead = { ownerId: string; generation: number };

function normalizeOwner(ownerId: string | null | undefined): string | null | undefined {
  return ownerId === undefined ? undefined : ownerId?.trim().toLowerCase() || null;
}

/** Invalidates private Creator Friends reads and actions when the account changes. */
export class CreatorCommunityOwnerFence {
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

  begin(): CreatorCommunityOwnerRead | null {
    if (!this.ownerId) return null;
    return { ownerId: this.ownerId, generation: this.generation };
  }

  isCurrent(read: CreatorCommunityOwnerRead): boolean {
    return this.ownerId === read.ownerId && this.generation === read.generation;
  }
}
