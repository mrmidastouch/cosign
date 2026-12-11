import { PublicPrimaryAction, SiteFooter, SiteHeader } from "@/components/public-shell";
import { BrandCampaignPreview } from "@/components/public-site-previews";
import { createPublicMetadata } from "@/lib/public-seo";
import styles from "../public-pages.module.css";

export const metadata = createPublicMetadata(
  "For brands | Cosign",
  "Publish campaign briefs, invite creators or review applications, agree on terms, and review submitted work.",
  "/brands",
);

const brandSteps = [
  {
    title: "Set the campaign scope",
    description: "Define the deliverables, requirements, and compensation in the brief.",
  },
  {
    title: "Choose a creator",
    description: "Review applications or invite a creator directly to the campaign.",
  },
  {
    title: "Agree and review",
    description: "Confirm terms before work begins, then review the submitted deliverables.",
  },
] as const;

export default function BrandsPage() {
  return (
    <div className={`public-marketing-shell ${styles.site} ${styles.brandPage}`}>
      <SiteHeader />
      <main id="main-content" className={styles.main} tabIndex={-1}>
        <div className={styles.intro}>
          <section className={`page-hero page-hero--brand ${styles.hero}`} aria-labelledby="brands-title">
            <div className="page-hero-inner">
              <h1 id="brands-title">Manage creator campaigns</h1>
              <p className="hero-lede">
                Publish briefs, choose creators, and review submitted work.
              </p>
              <div className="hero-actions">
                <PublicPrimaryAction fallbackHref="/how-it-works" fallbackLabel="See how it works" signupRole="brand" />
              </div>
            </div>
          </section>
          <div className={styles.previewSlot}><BrandCampaignPreview /></div>
        </div>

        <section className={styles.contentBand} aria-labelledby="brand-workflow-title">
          <div className={styles.contentRail}>
            <header className={styles.workflowHeading}>
              <h2 id="brand-workflow-title">From brief to review</h2>
            </header>
            <ol className={styles.roleSteps}>
              {brandSteps.map((step) => (
                <li className={styles.roleStep} key={step.title}>
                  <h3>{step.title}</h3>
                  <p>{step.description}</p>
                </li>
              ))}
            </ol>

          </div>
        </section>

      </main>
      <SiteFooter />
    </div>
  );
}
