import Link from "next/link";
import type { StaffIntegrationJobHealth as Health } from "@/lib/supabase/staff-integration-job-health";
import styles from "./staff-workspace.module.css";

function label(value: string) {
  return value.replaceAll("_", " ");
}

function time(value: string) {
  return new Intl.DateTimeFormat("en", {
    dateStyle: "medium", timeStyle: "short", timeZone: "UTC",
  }).format(new Date(value)) + " UTC";
}

function CountTable({ title, values }: { title: string; values: object }) {
  const rows = Object.entries(values).filter(
    (entry): entry is [string, number] => typeof entry[1] === "number" && entry[1] > 0,
  );
  return <div className={styles.analyticsTableWrap}>
    <table className={`${styles.analyticsTable} ${styles.analyticsCountTable}`}>
      <caption>{title}</caption>
      <thead><tr><th scope="col">Category</th><th scope="col">Count</th></tr></thead>
      <tbody>{rows.length
        ? rows.map(([key, total]) => <tr key={key}><td>{label(key)}</td><td>{total}</td></tr>)
        : <tr><td colSpan={2}>None in this view</td></tr>}</tbody>
    </table>
  </div>;
}

const providerNames = { tiktok: "TikTok", instagram: "Instagram", youtube: "YouTube" } as const;

export function StaffIntegrationJobHealth({
  appearance,
  health,
  state,
}: {
  appearance: "light" | "dark" | "system";
  health: Health | null;
  state: "ready" | "unavailable";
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
      <h1>Integration and job health</h1>
      <p className="staff-console__intro">
        Read-only status for TikTok, Instagram, and YouTube sign-in attempts and sync jobs. This view reports aggregate counts only; it cannot reconnect accounts, retry jobs, or change provider data.
      </p>

      {state === "unavailable" || !health
        ? <section className={styles.analyticsNotice} role="status">
            <h2>Integration health unavailable</h2>
            <p>This view requires an active Staff account, recent MFA, and explicit integration-health access. If you already have these, retry later.</p>
          </section>
        : <>
            <section className={styles.analyticsNotice} aria-labelledby="integration-window">
              <h2 id="integration-window">Current snapshot</h2>
              <p><strong>Recent activity:</strong> {time(health.windowStart)} to {time(health.generatedAt)}</p>
              <p>OAuth history covers seven days plus any still-pending or processing attempt. Sync counts describe the current state; work syncing for more than ten minutes is flagged as stale.</p>
            </section>
            {(["tiktok", "instagram", "youtube"] as const).map((provider) => {
              const item = health.providers[provider];
              return <section className="role-desk__section" key={provider} aria-labelledby={`integration-${provider}`}>
                <div className="role-desk__section-title">
                  <h2 id={`integration-${provider}`}>{providerNames[provider]}</h2>
                </div>
                <div className={styles.analyticsGrid}>
                  <CountTable title="OAuth attempt states" values={item.oauth.states}/>
                  <CountTable title="Allowlisted OAuth failure categories" values={item.oauth.errors}/>
                  <CountTable title="OAuth work needing attention" values={{
                    expired_pending: item.oauth.attention.expiredPending,
                    stale_processing: item.oauth.attention.staleProcessing,
                  }}/>
                  <CountTable title="Current sync states" values={item.sync.states}/>
                  <CountTable title="Allowlisted sync failure categories" values={item.sync.errors}/>
                  <CountTable title="Stale sync work" values={{ syncing_over_10_minutes: item.sync.staleSyncing }}/>
                </div>
              </section>;
            })}
          </>}

      <p className="staff-console__security-note">
        Error strings are mapped to fixed categories, with unrecognized values grouped as “unknown.” No creator identity, provider ID, OAuth state, token, URL, or raw provider response is returned or logged by this view.
      </p>
    </main>
  </div>;
}
