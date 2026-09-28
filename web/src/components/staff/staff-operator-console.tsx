import Link from "next/link";

export function StaffOperatorConsole({
  appearance,
  supportQueueEnabled,
}: {
  appearance: "light" | "dark" | "system";
  supportQueueEnabled: boolean;
}) {
  return <div className={`role-desk role-desk--${appearance} staff-workspace staff-console`}>
    <header className="role-desk__header staff-workspace__header">
      <Link href="/" aria-label="Cosign home">
        <img src="/cosign-wordmark.png" alt="Cosign"/>
      </Link>
      <nav className="staff-workspace__switch" aria-label="Workspace section">
        <Link href="/app/creator/desk">Creator</Link>
        <Link href="/app/brand/desk">Brand</Link>
      </nav>
      <span className="role-desk__role">Staff</span>
    </header>

    <main className="role-desk__main staff-console__main">
      <p className="role-desk__eyebrow">Staff tools</p>
      <h1>Operator console</h1>
      <p className="staff-console__intro">
        Choose a queue to review. Each tool checks its own Staff permission, MFA requirement,
        and audit trail. This page provides navigation only; it does not grant access to records.
      </p>

      <section className="role-desk__section" aria-labelledby="staff-console-queues">
        <div className="role-desk__section-title">
          <h2 id="staff-console-queues">Review queues</h2>
        </div>
        <div className="role-desk__cards staff-console__cards">
          <article className="staff-console__card">
            <span className="staff-console__status">Permission checked on open</span>
            <h3>Creator safety reports</h3>
            <p>Open a report only when your account has the review capability and required MFA.</p>
            <Link href="/staff/reports">Open report queue <span aria-hidden="true">→</span></Link>
          </article>

          {supportQueueEnabled
            ? <article className="staff-console__card">
                <span className="staff-console__status">Permission checked on open</span>
                <h3>Support tickets</h3>
                <p>View and reply only when support access is enabled for your Staff account.</p>
                <Link href="/staff/support">Open support queue <span aria-hidden="true">→</span></Link>
              </article>
            : <article className="staff-console__card staff-console__card--disabled">
                <span className="staff-console__status">Not enabled</span>
                <h3>Support tickets</h3>
                <p>The support queue stays closed until its backend and operator access are ready.</p>
              </article>}
        </div>
      </section>

      <p className="staff-console__security-note">
        Integration, payment, and audit tools are not connected in this build. No private records
        are loaded from the console.
      </p>
    </main>
  </div>;
}
