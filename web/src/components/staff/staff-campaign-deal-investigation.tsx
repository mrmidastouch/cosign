import Link from "next/link";
import type { StaffCampaignDealInvestigation as Investigation } from "@/lib/supabase/staff-campaign-deal-investigation";
import styles from "./staff-workspace.module.css";

function label(value: string) {
  return value.replaceAll("_", " ");
}

function date(value: string) {
  const parsed = new Date(value);
  return Number.isFinite(parsed.getTime())
    ? new Intl.DateTimeFormat("en", { dateStyle: "medium", timeStyle: "short", timeZone: "UTC" }).format(parsed) + " UTC"
    : "—";
}

function rows(values: Record<string, number>) {
  return Object.entries(values).filter(([, total]) => total > 0);
}

function countSummary(values: Record<string, number>) {
  const summary = rows(values).map(([status, total]) => `${total} ${label(status)}`).join(", ");
  return summary || "none";
}

export function StaffCampaignDealInvestigation({
  appearance,
  entityType,
  entityId,
  result,
  state,
}: {
  appearance: "light" | "dark" | "system";
  entityType: "campaign" | "deal";
  entityId: string;
  result: Investigation | null;
  state: "empty-query" | "invalid" | "ready" | "unavailable";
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
      <h1 className={styles.investigationHeading}>Campaign and deal investigation</h1>
      <p className="staff-console__intro">
        Look up one exact campaign or deal ID. This read-only view shows workflow state and counts; it excludes applicant pitches, messages, contract terms, payment amounts, provider IDs, and account contact details.
      </p>

      <form key={JSON.stringify([entityType, entityId])} className={styles.auditFilters} action="/staff/investigations" method="get">
        <label>
          Record type
          <select name="type" defaultValue={entityType}>
            <option value="campaign">Campaign</option>
            <option value="deal">Deal</option>
          </select>
        </label>
        <label>
          Exact record ID
          <input name="id" defaultValue={entityId} maxLength={36} minLength={36}
            required autoComplete="off" spellCheck={false} placeholder="UUID"/>
        </label>
        <button type="submit">Look up record</button>
        {entityId && <Link href="/staff/investigations">Clear</Link>}
      </form>

      {state === "empty-query"
        ? <section className={styles.analyticsNotice}>
            <h2>Enter a record ID</h2>
            <p>Each lookup is audited, including IDs that do not match a record.</p>
          </section>
        : state === "invalid"
          ? <section className={styles.analyticsNotice} role="status">
              <h2>Record ID not recognized</h2>
              <p>Choose Campaign or Deal and enter a complete UUID.</p>
            </section>
          : state === "unavailable"
            ? <section className={styles.analyticsNotice} role="status">
                <h2>Investigation unavailable</h2>
                <p>This view needs an active Staff account, recent MFA, and explicit campaign and deal investigation access. If you already have these, retry later.</p>
              </section>
            : result?.found === false
              ? <section className={styles.analyticsNotice} role="status">
                  <h2>No matching {entityType}</h2>
                  <p>The exact ID was not found. The lookup attempt has been audited.</p>
                </section>
              : result?.entity_type === "campaign"
                ? <>
                    <section className={styles.analyticsNotice} aria-labelledby="investigation-summary">
                      <h2 id="investigation-summary">Campaign state</h2>
                      <p><strong>Campaign:</strong> {label(result.campaign_type)} · {label(result.state)}</p>
                      <p><strong>Visibility:</strong> {label(result.visibility)} · <strong>Applications:</strong> {label(result.application_intake)}</p>
                      <p><strong>Published version:</strong> {result.published_version ?? "Not published"} · <strong>Deals:</strong> {result.deal_count}</p>
                      <p><strong>Created:</strong> {date(result.created_at)} · <strong>Updated:</strong> {date(result.updated_at)}</p>
                    </section>
                    <div className={styles.analyticsTableWrap}>
                      <table className={`${styles.analyticsTable} ${styles.analyticsCountTable}`}>
                        <caption>Application counts by current state. Applicant-provided content is not included.</caption>
                        <thead><tr><th scope="col">Application state</th><th scope="col">Count</th></tr></thead>
                        <tbody>{rows(result.applications).length
                          ? rows(result.applications).map(([status, total]) => <tr key={status}><td>{label(status)}</td><td>{total}</td></tr>)
                          : <tr><td colSpan={2}>No applications</td></tr>}</tbody>
                      </table>
                    </div>
                  </>
                : result?.entity_type === "deal"
                  ? <>
                      <section className={styles.analyticsNotice} aria-labelledby="investigation-summary">
                        <h2 id="investigation-summary">Deal state</h2>
                        <p><strong>Workflow:</strong> {label(result.stage)} · <strong>Campaign type:</strong> {label(result.campaign_type)}</p>
                        <p><strong>Contract:</strong> {label(result.contract_state)} · version {result.contract_version}</p>
                        <p><strong>Accepted:</strong> {date(result.accepted_at)} · <strong>Updated:</strong> {date(result.updated_at)}</p>
                        <p><strong>Payment cycles:</strong> {result.payment
                          ? `${result.payment.total} · Funds: ${countSummary(result.payment.funding_status_counts)} · Brand reports: ${countSummary(result.payment.submission_status_counts)}`
                          : "None"} (status only)</p>
                      </section>
                      <div className={styles.analyticsTableWrap}>
                        <table className={`${styles.analyticsTable} ${styles.analyticsCountTable}`}>
                          <caption>Deliverable counts by current state. Submission URLs and review feedback are not included.</caption>
                          <thead><tr><th scope="col">Deliverable state</th><th scope="col">Count</th></tr></thead>
                          <tbody>{rows(result.deliverables).filter(([status]) => status !== "total").length
                            ? rows(result.deliverables).filter(([status]) => status !== "total").map(([status, total]) => <tr key={status}><td>{label(status)}</td><td>{total}</td></tr>)
                            : <tr><td colSpan={2}>No deliverables</td></tr>}</tbody>
                        </table>
                      </div>
                    </>
                  : null}

      <p className="staff-console__security-note">
        Every lookup is recorded without storing private record content. This tool does not change campaign, deal, contract, deliverable, or payment data.
      </p>
    </main>
  </div>;
}
