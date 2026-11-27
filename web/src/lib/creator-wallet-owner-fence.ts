export type CreatorWalletOwnerRead = {
  ownerId: string;
  generation: number;
};

function normalizeOwner(ownerId: string | null | undefined): string | null | undefined {
  return ownerId === undefined ? undefined : ownerId?.trim().toLowerCase() || null;
}

/** Keeps payment history and preflight results tied to the Creator account that opened Wallet. */
export class CreatorWalletOwnerFence {
  private ownerId: string | null | undefined;
  private generation = 0;

  setOwner(ownerId: string | null | undefined): boolean {
    const nextOwnerId = normalizeOwner(ownerId);
    if (nextOwnerId === this.ownerId) return false;
    this.ownerId = nextOwnerId;
    this.generation += 1;
    return true;
  }

  begin(expectedOwnerId: string): CreatorWalletOwnerRead | null {
    const expected = normalizeOwner(expectedOwnerId);
    if (!expected || this.ownerId !== expected) return null;
    return { ownerId: expected, generation: this.generation };
  }

  isCurrent(read: CreatorWalletOwnerRead, expectedOwnerId: string): boolean {
    const expected = normalizeOwner(expectedOwnerId);
    return Boolean(expected && read.ownerId === expected
      && read.generation === this.generation && this.ownerId === expected);
  }
}
