import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";
import styles from "./page.module.css";

export const metadata = createPublicMetadata(
  "Support | Cosign",
  "Get community help in Cosign’s public Discord or contact support by email.",
  "/support",
);

export default function SupportLandingPage() {
  return (
    <div className={styles.site}>
      <SiteHeader />
      <main id="main-content" tabIndex={-1} className={styles.main} aria-labelledby="support-title">
        <section className={styles.landing}>
          <div className={styles.content}>
            <h1 id="support-title">Ask the community</h1>
            <p className={styles.intro}>
              Find help from creators and brands in the Cosign Discord.
            </p>
            <a
              className={styles.discord}
              href="https://discord.gg/GXcPAjk84h"
              target="_blank"
              rel="noopener noreferrer"
              aria-label="Open Cosign Discord in a new tab"
            >
              Open Discord
              <svg aria-hidden="true" viewBox="0 0 20 20" focusable="false">
                <path d="M5 15 15 5M6 5h9v9" />
              </svg>
            </a>
            <p className={styles.privateHelp}>
              Need account help?{" "}
              <a href="mailto:support@join-cosign.com">Email Cosign Support</a>
            </p>
          </div>

          <aside className={styles.privacy} aria-labelledby="support-privacy-title">
            <div className={styles.privacyCopy}>
              <h2 id="support-privacy-title">Keep personal details private</h2>
              <p>
                Discord posts are public. For account questions, email Cosign Support directly.
                Never include passwords, payment details, private messages, or campaign details.
              </p>
            </div>
          </aside>
        </section>
      </main>
      <SiteFooter />
    </div>
  );
}
