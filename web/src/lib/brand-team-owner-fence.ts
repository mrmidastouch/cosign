export type BrandTeamOwnerRead = { ownerId: string; generation: number };

function normalizeOwner(ownerId: string | null | undefined): string | null | undefined {
  return ownerId === undefined ? undefined : ownerId?.trim().toLowerCase() || null;
}

/** Binds Brand Team reads and mutations to the active authenticated owner. */
export class BrandTeamOwnerFence {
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

  invalidate(): void {
    this.generation += 1;
  }

  begin(expectedOwnerId?: string | null): BrandTeamOwnerRead | null {
    if (!this.ownerId) return null;
    if (expectedOwnerId !== undefined
        && normalizeOwner(expectedOwnerId) !== this.ownerId) return null;
    return { ownerId: this.ownerId, generation: this.generation };
  }

  isCurrent(read: BrandTeamOwnerRead, expectedOwnerId?: string | null): boolean {
    if (expectedOwnerId !== undefined
        && normalizeOwner(expectedOwnerId) !== read.ownerId) return false;
    return this.ownerId === read.ownerId && this.generation === read.generation;
  }
}
