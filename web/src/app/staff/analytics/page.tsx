import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { StaffProtectedPage } from "@/components/staff/staff-protected-page";
import { loadProductAnalyticsSummary } from "@/lib/supabase/product-analytics";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import styles from "@/components/staff/staff-workspace.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Workspace usage · Staff · Cosign",
  robots: { index: false, follow: false },
};

function label(value: string) {
  return value.replaceAll("_", " ").replace(/\b\w/g, (letter) => letter.toUpperCase());
}

export default async function ProductAnalyticsSummaryPage() {
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true") notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();

  let identities;
  try { identities = await loadAccountSignupIdentities(client); }
  catch { notFound(); }
  if (identities.role !== "staff") notFound();

  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  let rows = null;
  let unavailable = false;
  try { rows = await loadProductAnalyticsSummary(client); }
  catch { unavailable = true; }

  const view = <div className={`role-desk role-desk--${appearance} staff-workspace staff-console ${styles.console}`}>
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
      <h1>Workspace usage</h1>
      <p className="staff-console__intro">Opt-in activity from the last 30 days. Groups with fewer than five accounts stay hidden.</p>

      {unavailable
        ? <section className={styles.analyticsNotice} role="status">
            <h2>Summary unavailable</h2>
            <p>This account needs Staff access, MFA, and analytics permission.</p>
          </section>
        : rows?.length
          ? <div className={styles.analyticsTableWrap}>
              <table className={styles.analyticsTable}>
                <caption>Grouped event counts; no account-level rows are returned.</caption>
                <thead><tr><th scope="col">Role</th><th scope="col">Event</th><th scope="col">Workspace area</th><th scope="col">Events</th><th scope="col">Accounts</th></tr></thead>
                <tbody>{rows.map((row) => <tr key={`${row.role}:${row.eventName}:${row.routeKey}`}>
                  <td>{label(row.role)}</td><td>{label(row.eventName)}</td><td>{label(row.routeKey)}</td>
                  <td>{row.eventCount.toLocaleString()}</td><td>{row.contributingAccounts.toLocaleString()}</td>
                </tr>)}</tbody>
              </table>
            </div>
          : <section className={styles.analyticsNotice}>
              <h2>No reportable activity yet</h2>
              <p>Groups remain hidden until at least five accounts contribute.</p>
            </section>}

      <p className="staff-console__security-note">Only grouped counts appear here. Account-level activity and message content are excluded.</p>
    </main>
  </div>;
  return unavailable ? view : <StaffProtectedPage client={client} userId={data.user.id} appearance={appearance}>
    {() => view}
  </StaffProtectedPage>;
}
