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
  return <div className={styles.journeyOverview} aria-label="Campaign stages">
    <p>THE CAMPAIGN JOURNEY</p>
    <ol>
      <li><span>01</span><strong>Brief</strong><small>Review the scope</small></li>
      <li><span>02</span><strong>Selection</strong><small>Apply or accept an invitation</small></li>
      <li><span>03</span><strong>Terms</strong><small>Confirm the details</small></li>
      <li><span>04</span><strong>Delivery</strong><small>Submit work for review</small></li>
    </ol>
  </div>;
}
