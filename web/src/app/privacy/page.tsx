import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";
import styles from "./page.module.css";
import publicStyles from "../public-pages.module.css";

export const metadata = createPublicMetadata(
  "Privacy | Cosign",
  "Current availability of Cosign’s privacy information and data requests.",
  "/privacy",
);

const sections: Array<{
  label: string;
  heading: string;
  body?: string;
  details?: string[];
}> = [
  {
    label: "01",
    heading: "What remains under review",
    body: "Collection, use, sharing, security, analytics, and regional privacy rights remain under review.",
  },
  {
    label: "02",
    heading: "Data requests",
    details: [
      "Deletion, export, and retention details aren’t available.",
      "Discord is public, not private support. Don’t send private account requests or sensitive information there.",
    ],
  },
  {
    label: "03",
    heading: "Before using Cosign",
    body: "Don’t upload sensitive personal, financial, tax, or confidential business data until the privacy and retention policies are published.",
  },
];

export default function PrivacyPage() {
  return (
    <div className={publicStyles.site}>
      <SiteHeader />
      <main id="main-content" tabIndex={-1} className={styles.page} aria-labelledby="privacy-title">
        <header className={styles.heading}>
          <h1 id="privacy-title">Your privacy</h1>
          <div className={styles.status} role="note">
            <strong>A complete Privacy Policy isn’t available yet.</strong>
          </div>
        </header>

        <div className={styles.cards}>
          {sections.map(({ label, heading, body, details }) => (
            <section className={styles.card} key={heading} aria-labelledby={`privacy-${label}`}>
              <h2 id={`privacy-${label}`}>{heading}</h2>
              {body && <p>{body}</p>}
              {details && (
                <ul className={styles.details}>
                  {details.map((detail) => <li key={detail}>{detail}</li>)}
                </ul>
              )}
            </section>
          ))}
        </div>
      </main>
      <SiteFooter />
    </div>
  );
}
