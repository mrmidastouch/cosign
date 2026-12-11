import Link from "next/link";
import type { StaffNotificationDeliveryHealth as Health } from "@/lib/supabase/staff-notification-delivery-health";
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

export function StaffNotificationDeliveryHealth({
  appearance,
  health,
  state,
}: {
  appearance: "light" | "dark" | "system";
  health: Health | null;
  state: "ready" | "unavailable";
}) {
  const totals = health ? {
    overdueQueued: health.attention.overdueQueued,
    expiredSendingLeases: health.attention.expiredSendingLeases,
  } : null;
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
      <h1>Notification delivery health</h1>
      <p className="staff-console__intro">
        Aggregate queue status for the last seven days, plus work waiting beyond its scheduled time. This view does not expose recipients or message content and cannot retry or send deliveries.
      </p>

      {state === "unavailable" || !health
        ? <section className={styles.analyticsNotice} role="status">
            <h2>Delivery health unavailable</h2>
            <p>This view requires an active Staff account, recent MFA, and explicit notification delivery access. If you already have these, retry later.</p>
          </section>
        : <>
            <section className={styles.analyticsNotice} aria-labelledby="delivery-window">
              <h2 id="delivery-window">Queue snapshot</h2>
              <p><strong>Window:</strong> {time(health.windowStart)} to {time(health.generatedAt)}</p>
              <p><strong>Overdue queued:</strong> {totals?.overdueQueued} · <strong>Expired sending leases:</strong> {totals?.expiredSendingLeases}</p>
              <p>Queued and in-progress work is included even when it predates the seven-day history window.</p>
            </section>
            {(["email", "push"] as const).map((channel) => {
              const item = health.channels[channel];
              return <section className="role-desk__section" key={channel} aria-labelledby={`delivery-${channel}`}>
                <div className="role-desk__section-title">
                  <h2 id={`delivery-${channel}`}>{channel === "email" ? "Email" : "Push"}</h2>
                </div>
                <div className={styles.analyticsGrid}>
                  <CountTable title="Current and recent states" values={item.states}/>
                  <CountTable title="Allowlisted last error codes" values={item.errors}/>
                </div>
              </section>;
            })}
          </>}

      <p className="staff-console__security-note">
        Counts come from the durable notification outbox and do not confirm provider delivery beyond recorded worker state. This is read-only; no email or push is sent by opening the page.
      </p>
    </main>
  </div>;
}
