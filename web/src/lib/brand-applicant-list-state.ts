export type BrandApplicantListFilter =
  | "all" | "to_review" | "submitted" | "under_review"
  | "accepted" | "passed" | "withdrawn_by_creator" | "campaign_closed";

type ApplicationRow = {
  application_id: string;
  application_state: string;
};

function matchesFilter(state: string, filter: BrandApplicantListFilter): boolean {
  if (filter === "all") return true;
  if (filter === "to_review") return state === "submitted" || state === "under_review";
  return state === filter;
}

// Keep the visible page consistent with its active server-side filter after a
// confirmed decision. In particular, accepted/passed rows must disappear from
// the under-review list instead of remaining there with a contradictory state.
export function applyApplicantStateToList<T extends ApplicationRow>(
  rows: T[], applicationId: string, nextState: string,
  filter: BrandApplicantListFilter,
): T[] {
  return rows.flatMap((row) => {
    if (row.application_id !== applicationId) return [row];
    return matchesFilter(nextState, filter)
      ? [{ ...row, application_state: nextState }]
      : [];
  });
}
