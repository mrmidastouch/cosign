import Link from "next/link";
import styles from "./staff-workspace.module.css";

export function StaffOperatorConsole({
  appearance,
  supportQueueEnabled,
  disputesEnabled = false,
  accountDeletionReviewQueueEnabled,
  auditTrailEnabled,
  staffAccessManagementEnabled,
  partnerAccessEnabled = false,
  accountLookupEnabled,
  campaignDealInvestigationEnabled,
  notificationDeliveryHealthEnabled,
  integrationJobHealthEnabled,
  referralProgramConfigurationEnabled,
}: {
  appearance: "light" | "dark" | "system";
  supportQueueEnabled: boolean;
  disputesEnabled?: boolean;
  accountDeletionReviewQueueEnabled: boolean;
  auditTrailEnabled: boolean;
  staffAccessManagementEnabled: boolean;
  partnerAccessEnabled?: boolean;
  accountLookupEnabled: boolean;
  campaignDealInvestigationEnabled: boolean;
  notificationDeliveryHealthEnabled: boolean;
  integrationJobHealthEnabled: boolean;
  referralProgramConfigurationEnabled: boolean;
}) {
  return <div className={`role-desk role-desk--${appearance} staff-workspace staff-console ${styles.console}`}>
    <header className="role-desk__header staff-workspace__header">
      <Link href="/" aria-label="Cosign home">
        <img src="/cosign-wordmark-aligned.png" alt="Cosign"/>
      </Link>
      <nav className="staff-workspace__switch" aria-label="Workspace section">
        <Link href="/app/creator/desk">Creator</Link>
        <Link href="/app/brand/desk">Brand</Link>
      </nav>
      <span className="role-desk__role">Staff</span>
    </header>

    <main className="role-desk__main staff-console__main">
      <h1>Operator console</h1>
      <p className="staff-console__intro">
        Open a queue. Its access and MFA requirements are checked separately.
      </p>

      <section className="role-desk__section" aria-labelledby="staff-console-queues">
        <div className="role-desk__section-title">
          <h2 id="staff-console-queues">Review queues</h2>
        </div>
        <div className="role-desk__cards staff-console__cards">
          {campaignDealInvestigationEnabled && <article className="staff-console__card">
            <h3>Campaign and deal investigation</h3>
            <p>Read workflow state by exact ID; requires campaign and deal investigation access and MFA.</p>
            <Link href="/staff/investigations">Open investigation <span aria-hidden="true">→</span></Link>
          </article>}

          {notificationDeliveryHealthEnabled && <article className="staff-console__card">
            <h3>Notification delivery health</h3>
            <p>Read queue counts and overdue work only; requires delivery-health access and MFA.</p>
            <Link href="/staff/delivery-health">Open delivery health <span aria-hidden="true">→</span></Link>
          </article>}

          {integrationJobHealthEnabled && <article className="staff-console__card">
            <h3>Integration and job health</h3>
            <p>Read provider sign-in and sync aggregates only; requires integration-health access and MFA.</p>
            <Link href="/staff/integration-health">Open integration health <span aria-hidden="true">→</span></Link>
          </article>}

          {referralProgramConfigurationEnabled && <article className="staff-console__card">
            <h3>Referral program settings</h3>
            <p>Configure launch timing and the refund/dispute hold; changes require recent MFA and are audited.</p>
            <Link href="/staff/referrals">Manage referral settings <span aria-hidden="true">→</span></Link>
          </article>}

          {accountLookupEnabled && <article className="staff-console__card">
            <h3>Account lookup</h3>
            <p>Search public profile names and handles; requires account-lookup access and MFA.</p>
            <Link href="/staff/accounts">Open account lookup <span aria-hidden="true">→</span></Link>
          </article>}

          <article className="staff-console__card">
            <h3>Creator safety reports</h3>
            <p>Requires report-review access and MFA.</p>
            <Link href="/staff/reports">Open report queue <span aria-hidden="true">→</span></Link>
          </article>

          {disputesEnabled && <article className="staff-console__card">
            <h3>Completion disputes</h3>
            <p>Review deliverable disputes and record decisions.</p>
            <Link href="/staff/deal-disputes" prefetch={false}>Open dispute queue <span aria-hidden="true">→</span></Link>
          </article>}

          {accountDeletionReviewQueueEnabled && <article className="staff-console__card">
            <h3>Account deletion requests</h3>
            <p>Read-only request status; requires deletion-review access and MFA.</p>
            <Link href="/staff/account-deletion">Open review queue <span aria-hidden="true">→</span></Link>
          </article>}

          {supportQueueEnabled
            ? <article className="staff-console__card">
                <h3>Support tickets</h3>
                <p>Requires support access and MFA.</p>
                <Link href="/staff/support">Open support queue <span aria-hidden="true">→</span></Link>
              </article>
            : <article className="staff-console__card staff-console__card--disabled">
                <h3>Support tickets</h3>
                <p>Not available yet.</p>
              </article>}

          <article className="staff-console__card">
            <h3>Workspace usage</h3>
            <p>Grouped activity counts; groups under five accounts stay hidden.</p>
            <Link href="/staff/analytics">Open usage summary <span aria-hidden="true">→</span></Link>
          </article>

          {auditTrailEnabled && <article className="staff-console__card">
            <h3>Audit trail</h3>
            <p>Read-only operational events; private event details stay excluded.</p>
            <Link href="/staff/audit" prefetch={false}>Open audit trail <span aria-hidden="true">→</span></Link>
          </article>}

          {staffAccessManagementEnabled && <article className="staff-console__card">
            <h3>Staff access</h3>
            <p>Manage existing, email-confirmed Staff identities and their audited permissions. Requires recent MFA.</p>
            <Link href="/staff/access">Manage staff access <span aria-hidden="true">→</span></Link>
          </article>}
          {partnerAccessEnabled && <article className="staff-console__card">
            <h3>Partner access</h3>
            <p>Manage confirmed Partner accounts and their Brand assignments. Requires Staff access and MFA.</p>
            <Link href="/staff/partners" prefetch={false}>Manage Partner access <span aria-hidden="true">→</span></Link>
          </article>}
        </div>
      </section>

      <p className="staff-console__security-note">
        Sensitive views check explicit access and MFA. Payment operations remain unavailable.
      </p>
    </main>
  </div>;
}
