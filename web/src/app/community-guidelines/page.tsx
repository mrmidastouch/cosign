import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";
import styles from "./page.module.css";
import publicStyles from "../public-pages.module.css";

export const metadata = createPublicMetadata(
  "Community guidelines | Cosign",
  "Current availability of Cosign’s community rules and moderation process.",
  "/community-guidelines",
);

export default function CommunityGuidelinesPage() {
  return (
    <div className={publicStyles.site}>
      <SiteHeader />
      <main id="main-content" tabIndex={-1} className={styles.page} aria-labelledby="guidelines-title">
        <header className={styles.heading}>
          <h1 id="guidelines-title">Community guidelines</h1>
          <div className={styles.status} role="note">
            <strong>Community rules and moderation aren’t available yet.</strong>
          </div>
        </header>

        <div className={styles.cards}>
          <section className={styles.card} aria-labelledby="guidelines-rules-title">
            <h2 id="guidelines-rules-title">Rules and moderation</h2>
            <p>Rules, moderation ownership, and report and appeal procedures haven’t been published. Reports aren’t monitored.</p>
          </section>
          <section className={styles.card} aria-labelledby="guidelines-reports-title">
            <h2 id="guidelines-reports-title">Reports and appeals</h2>
            <p>Reports and appeals aren’t available. Keep personal or confidential information out of Cosign until reporting is enabled.</p>
          </section>
        </div>
      </main>
      <SiteFooter />
    </div>
  );
}
