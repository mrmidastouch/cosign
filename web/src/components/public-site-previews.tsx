import Link from "next/link";
import Image from "next/image";
import styles from "./public-site-previews.module.css";

export function HomeCampaignPreview() {
  return (
    <aside className={`${styles.preview} ${styles.homePreview}`} aria-label="Sample campaign brief">
      <div className={styles.campaignPreviewTop}>
        <p className={styles.kicker}>Published brief</p>
        <span className={styles.campaignType}>UGC</span>
      </div>
      <div className={styles.campaignPreviewBrand}>
        <span className={styles.brandMark} aria-hidden="true">C</span>
        <span className={styles.brandName}>Cosign QA Studio</span>
        <span className={styles.applicationStatus}>Accepting applications</span>
      </div>
      <h2>Staging QA · skincare creator campaign</h2>
      <dl className={styles.campaignPreviewDetails}>
        <div><dt>Deliverables</dt><dd>One short-form video concept and a caption.</dd></div>
        <div><dt>Flat fee</dt><dd>$125.00</dd></div>
      </dl>
      <Link className={styles.previewLink} href="/campaigns">View brief <span aria-hidden="true">→</span></Link>
    </aside>
  );
}

export function CreatorApplicationPreview() {
  return (
    <figure className={`${styles.productPreview} ${styles.creatorProductPreview}`}>
      <Image
        src="/images/campaign-preview/creator-ugc-hero.webp"
        alt="A creator filming a skincare routine on a phone."
        width={800}
        height={1000}
        sizes="(max-width: 900px) 100vw, (max-width: 1250px) 54vw, 650px"
        priority
      />
    </figure>
  );
}

export function BrandCampaignPreview() {
  return (
    <figure className={`${styles.productPreview} ${styles.brandProductPreview}`}>
      <Image
        src="/images/campaign-preview/brand-campaign-shoot-hero.webp"
        alt="A model walks through a sculptural campaign set in coral, lavender, and cobalt."
        width={800}
        height={1000}
        sizes="(max-width: 900px) 100vw, (max-width: 1250px) 54vw, 650px"
        priority
      />
    </figure>
  );
}

export function CampaignProductJourneyPreview() {
  return (
    <figure className={`${styles.productPreview} ${styles.journeyProductPreview}`}>
      <Image
        src="/images/home-campaign-workspace-angled.webp"
        alt="Campaign workspace preview, shown at an angle, with the brief, creator options, campaign terms, and deliverables in one view."
        width={1800}
        height={857}
        sizes="(max-width: 900px) 120vw, 58vw"
        priority
      />
    </figure>
  );
}
