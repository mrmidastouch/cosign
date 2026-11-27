import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";
import styles from "./page.module.css";
import publicStyles from "../public-pages.module.css";

export const metadata = createPublicMetadata(
  "Terms | Cosign",
  "Current availability of Cosign’s Terms of Service.",
  "/terms",
);

export default function TermsPage() {
  return (
    <div className={publicStyles.site}>
      <SiteHeader />
      <main id="main-content" tabIndex={-1} className={styles.page} aria-labelledby="terms-title">
        <header className={styles.heading}>
          <h1 id="terms-title">Terms of Service</h1>
          <div className={styles.status} role="note">
            <strong>Terms of Service aren’t available yet.</strong>
          </div>
        </header>

        <div className={styles.cards}>
          <section className={styles.card} aria-labelledby="terms-status-title">
            <h2 id="terms-status-title">Legal review</h2>
            <p>These terms remain under legal review:</p>
            <ul className={styles.disclosures}>
              <li>Eligibility, account rules, and Creator and Brand duties</li>
              <li>Content rights, fees, and payments</li>
              <li>Disputes, refunds, termination, and governing provisions</li>
            </ul>
            <p>This notice isn’t a user agreement.</p>
          </section>
          <section className={styles.card} aria-labelledby="terms-campaigns-title">
            <h2 id="terms-campaigns-title">Campaigns and agreements</h2>
            <p>Campaign and deal drafts aren’t signed contracts. No contract send/sign provider is connected.</p>
          </section>
        </div>
      </main>
      <SiteFooter />
    </div>
  );
}
