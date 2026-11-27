export type CreatorCircleOwnerRead = { ownerId: string; generation: number };

function normalizeOwner(ownerId: string | null | undefined): string | null | undefined {
  return ownerId === undefined ? undefined : ownerId?.trim().toLowerCase() || null;
}

/** Invalidates private Circle reads and actions when the authenticated Creator changes. */
export class CreatorCircleOwnerFence {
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

  begin(): CreatorCircleOwnerRead | null {
    if (!this.ownerId) return null;
    return { ownerId: this.ownerId, generation: this.generation };
  }

  isCurrent(read: CreatorCircleOwnerRead): boolean {
    return this.ownerId === read.ownerId && this.generation === read.generation;
  }
}
