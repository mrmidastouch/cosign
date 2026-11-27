import Link from "next/link";
import { PublicPrimaryAction, SiteFooter, SiteHeader } from "@/components/public-shell";
import { CampaignProductJourneyPreview } from "@/components/public-site-previews";
import { createPublicMetadata } from "@/lib/public-seo";
import styles from "../home.module.css";

export const metadata = createPublicMetadata(
  "How it works | Cosign",
  "See how brands and creators move from campaign requirements and selection to agreed terms, submitted work, and final review.",
  "/how-it-works",
);

const stages = [
  {
    number: "01",
    title: "Review the campaign",
    description: "Review the scope, deliverables, and compensation before applying.",
  },
  {
    number: "02",
    title: "Apply or accept an invitation",
    description: "Choose a Creator profile and connected account for the campaign.",
  },
  {
    number: "03",
    title: "Agree on the terms",
    description: "Both sides confirm the campaign terms before work begins.",
  },
  {
    number: "04",
    title: "Submit work for review",
    description: "Creators send the finished work to the Brand for review.",
  },
] as const;

export default function HowItWorksPage() {
  return (
    <div className={`public-marketing-shell ${styles.site} ${styles.howSite}`}>
      <SiteHeader />
      <main id="main-content" className={styles.main} tabIndex={-1}>
        <section className={styles.hero} aria-labelledby="how-title">
          <div className={styles.heroInner}>
            <div className={styles.heroCopy}>
              <h1 className={styles.heroTitle} id="how-title">How creator campaigns work</h1>
              <p className={styles.heroLede}>
                Brands publish briefs. Creators apply or accept invitations, confirm terms, and submit work for review.
              </p>
              <div className={styles.heroActions}>
                <PublicPrimaryAction fallbackHref="/campaigns" fallbackLabel="Browse campaigns" />
                <Link className={styles.browseLink} href="/creators">For creators</Link>
                <Link className={styles.browseLink} href="/brands">For brands</Link>
              </div>
            </div>
            <div className={styles.heroProduct}><CampaignProductJourneyPreview /></div>
          </div>
        </section>
        <section className={styles.campaignStages} aria-labelledby="workflow-title">
          <div className={styles.stageIntro}>
            <h2 id="workflow-title">From a brief to final review</h2>
          </div>
          <ol className={styles.stageList}>
            {stages.map((stage) => (
              <li key={stage.number}>
                <span className={styles.stageNumber} aria-hidden="true">{stage.number}</span>
                <div className={styles.stageCopy}>
                  <h3>{stage.title}</h3>
                  <p>{stage.description}</p>
                </div>
              </li>
            ))}
          </ol>
        </section>
      </main>
      <SiteFooter />
    </div>
  );
}
