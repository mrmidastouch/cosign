export function normalizeCreatorDealsOwnerId(ownerId: string | null | undefined): string | null {
  return ownerId?.trim().toLowerCase() || null;
}

export function creatorDealsSessionMatchesOwner(
  sessionOwnerId: string | null | undefined,
  expectedOwnerId: string,
): boolean {
  return normalizeCreatorDealsOwnerId(sessionOwnerId)
    === normalizeCreatorDealsOwnerId(expectedOwnerId);
}
