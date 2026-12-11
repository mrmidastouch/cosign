import Link from "next/link";
import type { StaffAccountProfile } from "@/lib/supabase/staff-account-lookup";
import styles from "./staff-workspace.module.css";

function pageUrl(
  query: string,
  kind: "creator" | "brand" | null,
  cursor: { name: string; id: string },
) {
  const params = new URLSearchParams({ q: query, after_name: cursor.name, after_id: cursor.id });
  if (kind) params.set("kind", kind);
  return `/staff/accounts?${params.toString()}`;
}

function kindLabel(value: StaffAccountProfile["kind"]) {
  return value === "creator" ? "Creator" : "Brand";
}

function formatDate(value: string) {
  const date = new Date(value);
  return Number.isFinite(date.getTime())
    ? new Intl.DateTimeFormat("en", { dateStyle: "medium", timeZone: "UTC" }).format(date)
    : "—";
}

export function StaffAccountLookup({
  appearance,
  query,
  kind,
  profiles,
  nextCursor,
  hasMore,
  state,
}: {
  appearance: "light" | "dark" | "system";
  query: string;
  kind: "creator" | "brand" | null;
  profiles: StaffAccountProfile[] | null;
  nextCursor: { name: string; id: string } | null;
  hasMore: boolean;
  state: "ready" | "empty-query" | "invalid" | "unavailable";
}) {
  return <div className={`role-desk role-desk--${appearance} staff-workspace staff-console ${styles.console}`}>
    <header className="role-desk__header staff-workspace__header">
      <Link href="/staff" aria-label="Back to Staff console">
        <img src="/cosign-wordmark-aligned.png" alt="Cosign"/>
      </Link>
      <nav className="staff-workspace__switch" aria-label="Staff navigation">
        <Link href="/staff">Staff tools</Link>
      </nav>
      <span className="role-desk__role">Staff</span>
    </header>

    <main className="role-desk__main staff-console__main">
      <Link href="/staff" className={styles.backLink}>‹&nbsp; Staff tools</Link>
      <h1>Account lookup</h1>
      <p className="staff-console__intro">
        Search Creator and Brand profiles by public name or handle. Contact details, sign-in email, and private messages are not shown.
      </p>

      <form key={JSON.stringify([query, kind])} className={styles.auditFilters} action="/staff/accounts" method="get">
        <label>
          Name or handle
          <input name="q" defaultValue={query} minLength={3} maxLength={80} required
            autoComplete="off" spellCheck={false} placeholder="Enter at least 3 characters"/>
        </label>
        <label>
          Profile type
          <select name="kind" defaultValue={kind ?? "all"}>
            <option value="all">All profiles</option>
            <option value="creator">Creators</option>
            <option value="brand">Brands</option>
          </select>
        </label>
        <button type="submit">Search profiles</button>
        {query && <Link href="/staff/accounts">Clear</Link>}
      </form>

      {state === "empty-query"
        ? <section className={styles.analyticsNotice}>
            <h2>Search profiles</h2>
            <p>Use at least three characters from a public profile name or handle.</p>
          </section>
        : state === "invalid"
          ? <section className={styles.analyticsNotice} role="status">
              <h2>Search not recognized</h2>
              <p>Use at least three characters and choose a valid profile type.</p>
            </section>
          : state === "unavailable"
            ? <section className={styles.analyticsNotice} role="status">
                <h2>Account lookup unavailable</h2>
                <p>This view needs an active Staff account, recent MFA, and explicit account-lookup access. If you already have these, retry later.</p>
              </section>
            : profiles?.length
              ? <div className={styles.analyticsTableWrap}>
                  <table className={styles.analyticsTable}>
                    <caption>Profile directory. Results are capped at 20 per page and every search is audited.</caption>
                    <thead><tr>
                      <th scope="col">Type</th><th scope="col">Profile</th>
                      <th scope="col">Visibility</th><th scope="col">Created (UTC)</th>
                    </tr></thead>
                    <tbody>{profiles.map((profile) => <tr key={profile.profile_id}>
                      <td>{kindLabel(profile.kind)}</td>
                      <td><strong>{profile.display_name}</strong><br/><span>@{profile.handle}</span></td>
                      <td>{profile.published ? "Public" : "Unpublished"}</td>
                      <td>{formatDate(profile.created_at)}</td>
                    </tr>)}</tbody>
                  </table>
                </div>
              : <section className={styles.analyticsNotice}>
                  <h2>No matching profiles</h2>
                  <p>Try another name or handle.</p>
                </section>}

      {state === "ready" && hasMore && nextCursor && <p>
        <Link className={styles.auditMore} href={pageUrl(query, kind, nextCursor)}>More profiles</Link>
      </p>}
      <p className="staff-console__security-note">
        Every search is recorded without storing the search text. This directory does not provide account email, contact details, or message content.
      </p>
    </main>
  </div>;
}
