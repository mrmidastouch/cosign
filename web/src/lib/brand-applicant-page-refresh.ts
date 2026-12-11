import { compareIsoTimestamps } from "./iso-timestamp.ts";
import { refreshLoadedPages } from "./refresh-loaded-pages.ts";
import type { ApplicantCursor, BrandApplicant } from "./supabase/brand-applicants";

function compareCursors(left: ApplicantCursor, right: ApplicantCursor): number {
  const time = compareIsoTimestamps(left.submittedAt, right.submittedAt);
  if (time === null) throw new Error("The application timestamp is invalid.");
  if (time !== 0) return time;
  const a = left.applicationId.toLowerCase();
  const b = right.applicationId.toLowerCase();
  return a < b ? -1 : a > b ? 1 : 0;
}

export function applicantBoundary(rows: readonly BrandApplicant[]): ApplicantCursor | null {
  const last = rows.at(-1);
  return last ? { submittedAt: last.submitted_at, applicationId: last.application_id } : null;
}

export function refreshApplicantPages(
  through: ApplicantCursor | null,
  read: (before: ApplicantCursor | null) => Promise<{ items: BrandApplicant[]; nextCursor: ApplicantCursor | null }>,
  isCurrent: () => boolean,
) {
  return refreshLoadedPages(1, read, (item) => item.application_id.toLowerCase(), isCurrent,
    through ? { cursor: through, compare: compareCursors } : undefined);
}
