import Image from "next/image";
import Link from "next/link";
import { PublicPrimaryAction, SiteFooter, SiteHeader } from "@/components/public-shell";
import { CreatorApplicationPreview } from "@/components/public-site-previews";
import { createPublicMetadata } from "@/lib/public-seo";
import styles from "../public-pages.module.css";

export const metadata = createPublicMetadata(
  "For creators | Cosign",
  "Browse campaign briefs, compare requirements and compensation, and apply with your creator profile.",
  "/creators",
);

export default function CreatorsPage() {
  return (
    <div className={`public-marketing-shell ${styles.site} ${styles.creatorPage}`}>
      <SiteHeader />
      <main id="main-content" className={styles.main} tabIndex={-1}>
        <div className={styles.intro}>
          <section className={`page-hero ${styles.hero}`} aria-labelledby="creators-title">
            <div className="page-hero-inner">
              <h1 id="creators-title">Find creator campaigns</h1>
              <p className="hero-lede">
                Browse briefs, apply, and track accepted work through delivery.
              </p>
              <div className="hero-actions">
                <PublicPrimaryAction fallbackHref="/campaigns" fallbackLabel="Browse campaigns" signupRole="creator" />
              </div>
            </div>
          </section>
          <div className={styles.previewSlot}><CreatorApplicationPreview /></div>
        </div>

        <section className={styles.contentBand} aria-labelledby="creator-workflow-title">
          <div className={styles.contentRail}>
            <header className={styles.workflowHeading}>
              <h2 id="creator-workflow-title">Review a campaign brief</h2>
            </header>
            <article className={styles.featuredCampaign} aria-labelledby="featured-campaign-title">
              <figure className={styles.featuredCampaignImage}>
                <Image
                  src="/images/campaign-preview/skincare-tube.webp"
                  alt="An unbranded skincare tube on a warm neutral set."
                  width={800}
                  height={1000}
                  sizes="(max-width: 760px) 100vw, 40vw"
                  quality={82}
                />
              </figure>
              <div className={styles.featuredCampaignDetails}>
                <div className={styles.featuredCampaignBrand}>
                  <span>Example brief</span>
                  <span className={styles.featuredCampaignKind}>UGC</span>
                </div>
                <h3 id="featured-campaign-title">Skincare creator campaign</h3>
                <dl className={styles.featuredCampaignTerms}>
                  <div><dt>Deliverables</dt><dd>One video concept and a caption</dd></div>
                  <div><dt>Compensation</dt><dd>$125.00 flat fee</dd></div>
                </dl>
                <div className={styles.featuredCampaignFooter}>
                  <Link href="/campaigns">Browse campaigns <span aria-hidden="true">→</span></Link>
                </div>
              </div>
            </article>

          </div>
        </section>

      </main>
      <SiteFooter />
    </div>
  );
}
