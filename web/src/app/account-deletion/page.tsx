import Link from "next/link";
import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "Account deletion | Cosign",
  "Current account deletion availability for the Cosign pre-launch preview.",
  "/account-deletion",
);

export default function AccountDeletionPage() {
  return (
    <>
      <SiteHeader />
      <main id="main-content" tabIndex={-1} className="account-deletion" aria-labelledby="account-deletion-title">
        <p className="eyebrow">Pre-launch service status</p>
        <h1 id="account-deletion-title">Account deletion</h1>
        <div className="account-deletion__notice" role="note">
          <strong>Account deletion is not available in the current preview.</strong>
          <p>This page cannot accept or schedule a deletion request. Cosign has not launched a staffed account-deletion channel, so there is no response time to promise.</p>
        </div>

        <section aria-labelledby="account-deletion-flow-title">
          <h2 id="account-deletion-flow-title">What you can do now</h2>
          <p>There is no in-app or web action that deletes a Cosign account. Signing out ends a session; it does not delete an account or its data. Avoid adding information to the pre-launch preview that you do not want stored there.</p>
        </section>

        <section aria-labelledby="account-deletion-data-title">
          <h2 id="account-deletion-data-title">Data and retention</h2>
          <p>Because deletion is not implemented, this page cannot confirm that account, profile, campaign, message, or support data has been removed. Cosign has not published a complete retention schedule or the legal, financial, and audit exceptions that may apply. Those details need to match the implemented deletion process and receive privacy review before launch.</p>
        </section>

        <section aria-labelledby="account-deletion-providers-title">
          <h2 id="account-deletion-providers-title">Social accounts</h2>
          <p>Provider-backed social account authorization is not enabled in this preview. A displayed social handle is not an authorization connection, and Cosign cannot revoke access granted directly to another service. Manage any direct authorization in that service’s own security settings.</p>
        </section>

        <p className="account-deletion__disclaimer">This is a pre-launch status notice, not a final privacy or retention policy. Final account-deletion instructions will be published after the deletion flow, retention rules, provider-disconnection behavior, and request-handling process are in place and reviewed.</p>
        <Link className="text-link" href="/">Back to Cosign</Link>
      </main>
      <SiteFooter />
    </>
  );
}
