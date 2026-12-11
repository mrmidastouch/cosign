"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import type { AccountDeletionReviewPage } from "@/lib/supabase/account-deletion-review";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { observeStaffSession, type StaffSessionStatus } from "@/lib/supabase/staff-session";
import styles from "./staff-workspace.module.css";

function formatTime(value: string | null) {
  if (!value) return "Not set";
  const date = new Date(value);
  return Number.isFinite(date.getTime())
    ? new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" }).format(date)
    : "Time unavailable";
}

function statusLabel(status: string) {
  if (status === "confirmed_pending_review") return "Awaiting review";
  if (status === "scheduled") return "Scheduled";
  return "Processing";
}

export function AccountDeletionReviewQueue({ userId, page, appearance }: {
  userId: string;
  page: AccountDeletionReviewPage | null;
  appearance: "light" | "dark" | "system";
}) {
  const [access, setAccess] = useState<StaffSessionStatus>("checking");
  useEffect(() => observeStaffSession(createBrowserSupabaseClient(), userId, (next) => {
    // The queue's server-provided page belongs to the original MFA session.
    setAccess((current) => current === "changed" ? current : next);
  }), [userId]);

  const nextHref = page?.nextCursor
    ? `/staff/account-deletion?${new URLSearchParams({
      before_at: page.nextCursor.confirmed_at,
      before_id: page.nextCursor.request_id,
    }).toString()}`
    : null;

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
      <h1>Account deletion requests</h1>
      <p className="staff-console__intro">
        Confirmed owner requests and the current account checks. No account identity or message content is shown here.
      </p>

      <section className={styles.analyticsNotice} aria-label="Review boundary">
        <h2>Review only</h2>
        <p>This queue cannot approve a deletion, schedule it, or erase data. Privacy and operations approval plus the separately gated worker are still required.</p>
      </section>

      {access !== "ready" ? <section className={styles.analyticsNotice} role="status">
        {access === "checking" ? <p>Checking your Staff sign-in…</p> : <>
          <p>Refresh the queue to verify Staff access.</p>
          <a className={styles.backLink} href="/staff/account-deletion">Refresh queue</a>
        </>}
      </section> : <>
      <div className="staff-reports__toolbar">
        <span>{page?.requests.length ? `${page.requests.length} shown` : "No active requests"}</span>
        <a className={styles.backLink} href="/staff/account-deletion">Refresh queue</a>
      </div>

      {page === null
        ? <section className={styles.analyticsNotice} role="status">
          <h2>Queue unavailable</h2>
          <p>Cosign couldn’t load the review queue. Refresh to try again.</p>
        </section>
        : page.requests.length === 0
        ? <section className={styles.analyticsNotice} aria-live="polite">
          <h2>No confirmed requests to review</h2>
          <p>Only owner-confirmed requests appear in this queue.</p>
        </section>
        : <div className={styles.analyticsTableWrap}>
          <table className={styles.analyticsTable}>
            <caption>Request IDs are shown for operational reference. Each queue read is audited.</caption>
            <thead><tr>
              <th scope="col">Request</th><th scope="col">Status</th>
              <th scope="col">Confirmed</th><th scope="col">Cancellation deadline</th>
              <th scope="col">Current holds</th>
            </tr></thead>
            <tbody>{page.requests.map((request) => {
              const allHolds: Array<[string, number]> = [
                ["Brand ownership transfers", request.workspace_ownership_transfer_count],
                ["Active deals", request.active_deal_count],
                ["Unresolved payments", request.unresolved_payment_count],
                ["Open safety cases", request.open_safety_case_count],
                ["Connected social accounts", request.connected_social_account_count],
                ["Unresolved support requests", request.unresolved_support_ticket_count],
                ["Open wallet withdrawals", request.open_wallet_withdrawal_count],
              ];
              const holds = allHolds.filter(([, count]) => count > 0);
              return <tr key={request.request_id}>
                <td><code>{request.request_id}</code><br/><small>Opened {formatTime(request.requested_at)}</small></td>
                <td>{statusLabel(request.status)}</td>
                <td>{formatTime(request.confirmed_at)}</td>
                <td>{formatTime(request.cancellation_deadline_at)}</td>
                <td>{holds.length
                  ? holds.map(([label, count]) => `${count} ${label}`).join(" · ")
                  : request.eligible ? "None in current preflight" : "Preflight needs refresh"}</td>
              </tr>;
            })}</tbody>
          </table>
        </div>}

      {nextHref && <p><Link className={styles.backLink} href={nextHref} prefetch={false}>Older requests&nbsp; →</Link></p>}
      </>}
      <p className="staff-console__security-note">
        Access requires a separately provisioned account-deletion review capability and MFA. This view returns no owner email, profile details, or private messages.
      </p>
    </main>
  </div>;
}
