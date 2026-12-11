import Link from "next/link";
import type { StaffAuditEvent } from "@/lib/supabase/staff-audit-trail";
import styles from "./staff-workspace.module.css";

function eventLabel(value: string) {
  return value.replaceAll("_", " ");
}

function pageUrl(filters: { action: string; subjectType: string }, beforeId?: string) {
  const query = new URLSearchParams();
  if (filters.action) query.set("action", filters.action);
  if (filters.subjectType) query.set("subject_type", filters.subjectType);
  if (beforeId) query.set("before_id", beforeId);
  const suffix = query.toString();
  return suffix ? "/staff/audit?" + suffix : "/staff/audit";
}

export function StaffAuditTrail({
  appearance,
  events,
  filters,
  nextBeforeId,
  hasMore,
  state,
}: {
  appearance: "light" | "dark" | "system";
  events: StaffAuditEvent[] | null;
  filters: { action: string; subjectType: string };
  nextBeforeId: string | null;
  hasMore: boolean;
  state: "ready" | "invalid" | "unavailable";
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
      <h1>Audit trail</h1>
      <p className="staff-console__intro">
        Operational events from the last 90 days. Private event details and message content are excluded.
      </p>

      <form key={JSON.stringify(filters)} className={styles.auditFilters} action="/staff/audit" method="get">
        <label>
          Action
          <input name="action" defaultValue={filters.action} maxLength={80}
            pattern="[a-z0-9_:\-]{1,80}" autoComplete="off" spellCheck={false}/>
        </label>
        <label>
          Subject type
          <input name="subject_type" defaultValue={filters.subjectType} maxLength={80}
            pattern="[a-z0-9_:\-]{1,80}" autoComplete="off" spellCheck={false}/>
        </label>
        <button type="submit">Filter events</button>
        {(filters.action || filters.subjectType) && <Link href="/staff/audit" prefetch={false}>Clear filters</Link>}
      </form>

      {state === "invalid"
        ? <section className={styles.analyticsNotice} role="status">
            <h2>Filter not recognized</h2>
            <p>Use lowercase letters, numbers, underscores, colons, or hyphens.</p>
          </section>
        : state === "unavailable"
          ? <section className={styles.analyticsNotice} role="status">
              <h2>Audit trail unavailable</h2>
              <p>This view needs an active Staff account, recent MFA, and explicit audit access. If you already have these, retry later.</p>
            </section>
          : events?.length
            ? <div className={styles.analyticsTableWrap}>
                <table className={styles.analyticsTable}>
                  <caption>Read-only event summary. Select a row’s identifiers only when matching an authorized incident.</caption>
                  <thead><tr>
                    <th scope="col">Time (UTC)</th><th scope="col">Actor</th><th scope="col">Action</th>
                    <th scope="col">Subject</th><th scope="col">Subject ID</th><th scope="col">Request ID</th>
                  </tr></thead>
                  <tbody>{events.map((event) => <tr key={event.event_id}>
                    <td>{new Date(event.occurred_at).toISOString().replace("T", " ").slice(0, 16)}</td>
                    <td><code>{event.actor_user_id ?? "System"}</code></td>
                    <td>{eventLabel(event.action)}</td>
                    <td>{eventLabel(event.subject_type)}</td>
                    <td><code>{event.subject_id}</code></td>
                    <td><code>{event.request_id ?? "—"}</code></td>
                  </tr>)}</tbody>
                </table>
              </div>
            : <section className={styles.analyticsNotice}>
                <h2>No matching events</h2>
                <p>Try another filter. New events appear as operational actions occur.</p>
              </section>}

      {state === "ready" && hasMore && nextBeforeId && <p>
        <Link className={styles.auditMore} href={pageUrl(filters, nextBeforeId)} prefetch={false}>Load older events</Link>
      </p>}
      <p className="staff-console__security-note">
        Every page read is recorded. Filter the action “staff_audit_trail_read” to review access history. Private event details are excluded.
      </p>
    </main>
  </div>;
}
