export function creatorAccountSetupLabel(value: string | null | undefined): string | null {
  if (value === "new_account") return "New Creator account";
  if (value === "existing_account") return "Existing Creator account";
  return null;
}

export function accountAgeLabel(value: string | null | undefined): string | null {
  switch (value) {
    case "none": return "No minimum";
    case "3_months": return "At least 3 months";
    case "6_months": return "At least 6 months";
    case "1_year": return "At least 1 year";
    default: return null;
  }
}

export function hasValidUgcEligibility(value: unknown): boolean {
  if (value === undefined || value === null) return true;
  if (typeof value !== "object" || Array.isArray(value)) return false;
  const detail = value as Record<string, unknown>;
  const setup = detail.creator_account_setup;
  const followers = detail.follower_minimum;
  const age = detail.account_age_minimum;
  return (setup === undefined || setup === null ||
      setup === "new_account" || setup === "existing_account") &&
    (followers === undefined || followers === null ||
      (Number.isSafeInteger(followers) && Number(followers) >= 0 && Number(followers) <= 100_000_000)) &&
    (age === undefined || age === null || (typeof age === "string" && accountAgeLabel(age) !== null)) &&
    !(setup === "new_account" && age != null);
}
