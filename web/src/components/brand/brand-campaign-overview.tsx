import Image from "next/image";
import Link from "next/link";
import type { ReactNode } from "react";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { BrandCampaignNavigation } from "./brand-campaign-navigation";
import styles from "./brand-campaign-overview.module.css";

export type CampaignOverviewModel = {
  campaignId: string;
  workspaceId: string;
  brandName: string;
  title: string;
  kindLabel: string;
  kind: "tiktok_shop" | "ugc" | "meta_ads";
  state: "draft" | "pending_checks" | "published" | "paused" | "filled_or_closed" | "archived" | "removed";
  stateLabel: string;
  intakeLabel: string;
  compensation: string;
  deadline: string;
  visibility: string;
  brief: string;
  deliverablesSummary: string;
  deliverables: { title: string; instructions: string | null }[];
  imageUrls: string[];
  applicantCount?: number | null;
  acceptingApplications: boolean;
  hasUnpublishedEdits?: boolean;
};

function Stat({ label, children }: { label: string; children: ReactNode }) {
  return <div className={styles.stat}><dt>{label}</dt><dd>{children}</dd></div>;
}

export function BrandCampaignOverview({
  data, appearance = "system", ready = {}, preview = false, canEdit = false, canReview = false,
  reportReady = false, listingAction,
}: {
  data: CampaignOverviewModel;
  appearance?: "light" | "dark" | "system";
  ready?: Record<string, boolean>;
  preview?: boolean;
  canEdit?: boolean;
  canReview?: boolean;
  reportReady?: boolean;
  listingAction?: ReactNode;
}) {
  const campaignRoot = `/brand/campaigns/${encodeURIComponent(data.campaignId)}`;
  const workspaceQuery = `?workspace=${encodeURIComponent(data.workspaceId)}`;
  const applicantsHref = !preview && canReview ? `${campaignRoot}/applicants${workspaceQuery}` : undefined;
  const applicantLabel = data.applicantCount === null || data.applicantCount === undefined
    ? "Unavailable"
    : `${data.applicantCount} ${data.applicantCount === 1 ? "application" : "applications"}`;
  const fallbackPhotos = [
    "/images/campaign-preview/skincare-tube.webp",
    "/images/campaign-preview/skincare-in-use.webp",
    "/images/campaign-preview/moisturizer-texture.webp",
  ];
  const photos = data.imageUrls.length ? data.imageUrls.slice(0, 3) : preview ? fallbackPhotos : [];

  return <div className={`role-desk role-desk--brand role-desk--${appearance} ${styles.page}`}
    data-preview={preview ? "true" : undefined}>
    <main className={styles.workspace}>
        <div className={styles.topline}>
          <Link href={`/brand/campaigns${workspaceQuery}`}><span aria-hidden="true">‹</span> Campaigns</Link>
          {!preview && canEdit && <Link className={styles.editLink} href={`${campaignRoot}/edit${workspaceQuery}`}>Edit campaign</Link>}
        </div>

        <div className={styles.heading}>
          <div className={styles.headingTitle}>
            <h1 id="campaign-title">{data.title || "Untitled campaign"}</h1>
          </div>
          <div className={styles.headingActions}>
            <span className={`${styles.kind} ${styles[`kind_${data.kind}`]}`}>{data.kindLabel}</span>
            <span className={`${styles.status} ${data.acceptingApplications ? styles.statusOpen : ""}`}>
              <span aria-hidden="true" />{data.state === "published" ? data.intakeLabel : data.stateLabel}
            </span>
            {applicantsHref && <Link className={styles.reviewLink} href={applicantsHref}>Review applicants</Link>}
          </div>
        </div>

        <BrandCampaignNavigation className={styles.tabs} current="overview"
          overviewHref={`${campaignRoot}${workspaceQuery}`} applicantsHref={applicantsHref}
          reportHref={!preview && reportReady ? `${campaignRoot}/report${workspaceQuery}` : undefined}
          inboxHref={!preview && ready.Inbox ? `/brand/inbox${workspaceQuery}` : undefined} />

        <section className={`${styles.overview} ${photos.length ? styles.overviewWithMedia : ""}`}
          id="overview" aria-label="Campaign overview" tabIndex={-1}>
          {photos.length > 0 && <div className={styles.gallery} aria-label="Campaign images">
            {photos.map((src, index) => <div className={styles.photo} key={`${src}-${index}`}>
              <Image src={src} alt={`Campaign product photo ${index + 1}`}
                width={760} height={620} unoptimized={!src.startsWith("/")} priority={preview} />
            </div>)}
          </div>}

          <section className={styles.details} aria-labelledby="campaign-details-title">
            <h2 id="campaign-details-title">Campaign details</h2>
            {data.hasUnpublishedEdits && <p className={styles.versionNote}>Showing the last published brief. A newer draft is in the editor.</p>}
            <dl>
              <Stat label="Format">{data.kindLabel}</Stat>
              <Stat label="Compensation">{data.compensation || "To be agreed"}</Stat>
              <Stat label="Applications to this brief">{applicantLabel}</Stat>
              <Stat label="Deadline">{data.deadline || "Not set"}</Stat>
            </dl>
          </section>
        </section>

        <div className={styles.contentGrid}>
          <section className={styles.brief} aria-labelledby="campaign-brief-title">
            <div className={styles.sectionHeading}><h2 id="campaign-brief-title">Brief</h2></div>
            <p>{data.brief || "No brief has been added yet."}</p>
            {data.visibility && <div className={styles.briefFoot}><span>Visibility</span><strong>{data.visibility}</strong></div>}
          </section>

          <section className={styles.deliverables} id="deliverables" aria-labelledby="deliverables-title" tabIndex={-1}>
            <div className={styles.sectionHeading}><h2 id="deliverables-title">Deliverables</h2></div>
            {data.deliverablesSummary && <p className={styles.deliverablesSummary}>{data.deliverablesSummary}</p>}
            {!data.deliverablesSummary && data.deliverables.length === 0 &&
              <p className={styles.deliverablesSummary}>No deliverables added.</p>}
            {data.deliverables.length > 0 && <ul>
              {data.deliverables.map((item, index) => <li key={item.title + index}>
                <span><strong>{item.title}</strong>{item.instructions && <small>{item.instructions}</small>}</span>
              </li>)}
            </ul>}
          </section>
        </div>

        {listingAction}
    </main>
    {!preview && <DeskNavigation role="brand" current="Campaigns" workspaceId={data.workspaceId} identityName={data.brandName}
      ready={{ Desk: ready.Desk ?? true, Campaigns: true, Creators: ready.Creators ?? true,
        Contracts: ready.Contracts ?? true, Inbox: ready.Inbox ?? true }} />}
  </div>;
}
