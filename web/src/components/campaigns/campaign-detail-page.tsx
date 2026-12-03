import { notFound, redirect } from "next/navigation";
import Link from "next/link";
import {
  contentReportsPreviewReady, creatorDealsPreviewReady, creatorNotificationsPreviewReady, emailSignInReady,
} from "@/lib/onboarding-preview-gate";
import { publicEmailSignupReady } from "@/components/public-shell";
import { ContentSafetyReport } from "@/components/support/content-safety-report";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { getPublicAuthState } from "@/lib/supabase/request-scope";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import { createAnonymousSupabaseClient } from "@/lib/supabase/public-profiles";
import { applicationsOpen, campaignApplicationEntry, campaignIntakeLabel, futureApplicationDeadline } from "@/lib/campaign-intake";
import { CampaignApplication } from "@/components/board/campaign-application";
import {
  getApplicationReceipt, getCreatorApplicationStatus,
  listCreatorConnections,
} from "@/lib/supabase/applications";
import {
  getPublicCampaignDetail, getPublicCampaignDetailMedia,
  type PublicCampaignDetail,
} from "@/lib/supabase/public-campaign-detail";
import { formatMinorCurrency } from "@/lib/money-format.mjs";
import { creatorCampaignOnboardingReturnTo } from "@/lib/supabase/email-auth-routing.mjs";
import { loadAppearance } from "@/lib/supabase/appearance";
import { accountAgeLabel, creatorAccountSetupLabel } from "@/lib/ugc-account-requirements";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import { readPublicCampaignApplication } from "@/lib/public-campaign-application-read";
import styles from "./campaign-detail.module.css";

export const dynamic = "force-dynamic";

type PageProps = {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ version?: string | string[] }>;
  returnHref?: string;
  publicRoute?: boolean;
};

const kindLabels = {
  tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads",
};

function safeExternalUrl(value: string | null): string | null {
  if (!value) return null;
  try {
    const url = new URL(value);
    return ["https:", "http:"].includes(url.protocol) && url.hostname ? url.href : null;
  } catch {
    return null;
  }
}

function money(minor: number | null, currency: string | null): string | null {
  return formatMinorCurrency(minor, currency);
}

function DetailSection({ title, children, className = "" }: {
  title: string;
  children: React.ReactNode;
  className?: string;
}) {
  return <section className={`campaign-detail__section ${className}`}>
    <h2>{title}</h2>{children}
  </section>;
}

function DetailRow({ label, children }: { label: string; children: React.ReactNode }) {
  return <div className={styles.detailRow}><dt>{label}</dt><dd>{children}</dd></div>;
}

function Terms({ detail }: { detail: PublicCampaignDetail }) {
  const flat = money(detail.flat_pay_minor, detail.currency_code);
  const additionalTerms = [
    ["Commission", detail.commission_terms],
    ["Product", detail.product_terms],
    ["Reimbursement", detail.reimbursement_terms],
  ].filter((entry): entry is [string, string] => Boolean(entry[1]));
  return <DetailSection title="Compensation & deliverables" className={styles.termsPanel}>
    {(flat || detail.deliverables_summary) && <div className={styles.termsOverview}>
      {flat && <div className={styles.compensationValue}>
        <span>Compensation</span><strong>{flat}<small> flat</small></strong>
      </div>}
      {detail.deliverables_summary && <div className={styles.deliverablesOverview}>
        <span>Deliverables overview</span><p>{detail.deliverables_summary}</p>
      </div>}
    </div>}
    {additionalTerms.length > 0 && <dl className={styles.additionalTerms}>
      {additionalTerms.map(([label, value]) => <DetailRow key={label} label={label}>{value}</DetailRow>)}
    </dl>}
    {detail.deliverable_items.length > 0 && <div className={styles.deliverableChecklist}>
      <h3>Deliverable checklist</h3>
      <ul className={styles.deliverables}>
        {detail.deliverable_items.map((item) => <li key={item.id}>
          <strong>{item.title}</strong>{item.instructions && <p>{item.instructions}</p>}
        </li>)}
      </ul>
    </div>}
    {!flat && additionalTerms.length === 0 && <p className={styles.noCompensation}>
      Compensation details are not available in this brief.
    </p>}
  </DetailSection>;
}

export default async function CampaignDetailPage({ params, searchParams,
  returnHref = "/campaigns", publicRoute = false }: PageProps) {
  const client = await createServerSupabaseClient();
  const auth = await getPublicAuthState(client);
  const user = auth.user;
  let accountReadFailed = auth.status === "unavailable";
  const appearance = publicRoute ? "dark"
    : user ? await withBoardReadTimeout(loadAppearance(client)).catch(() => null) ?? "system" : "dark";
  let viewerRole: "creator" | "brand" | "staff" | "conflict" | "unassigned" | null = null;
  let resume: Awaited<ReturnType<typeof loadCreatorOnboardingResume>> | null = null;
  if (user) {
    try {
      const identities = await withBoardReadTimeout(loadAccountSignupIdentities(client));
      viewerRole = identities.role;
      if (identities.role === "creator") resume = await withBoardReadTimeout(loadCreatorOnboardingResume(client));
    } catch {
      // Public brief access does not depend on private account state. If a
      // session cannot be resolved, keep the brief readable and omit Apply.
      accountReadFailed = true;
    }
  }
  const creatorReady = resume?.kind === "creator_ready";
  const browseOnly = resume?.kind === "creator_draft";

  const [{ id }, query] = await Promise.all([params, searchParams]);
  const versionValue = typeof query.version === "string" ? query.version : undefined;
  if (query.version !== undefined && (!versionValue || !/^[1-9]\d*$/.test(versionValue)
      || !Number.isSafeInteger(Number(versionValue)))) notFound();
  const expectedVersion = versionValue ? Number(versionValue) : undefined;
  const publicClient = createAnonymousSupabaseClient();
  const campaignBasePath = returnHref === "/board" ? "/board/campaigns" : "/campaigns";
  let detail = await getPublicCampaignDetail(publicClient, id, expectedVersion);
  if (!detail && expectedVersion !== undefined) {
    const current = await getPublicCampaignDetail(publicClient, id);
    if (current) redirect(`${campaignBasePath}/${encodeURIComponent(id)}?version=${current.published_version}`);
  }
  if (!detail) notFound();
  let applicationStatus = null;
  let existingReceipt: string | null = null;
  let applicationReadFailed = accountReadFailed;
  if (creatorReady && user) {
    try {
      const application = await readPublicCampaignApplication(
        () => getCreatorApplicationStatus(client, detail.campaign_id, detail.published_version),
        () => getApplicationReceipt(client, detail.campaign_id, detail.published_version),
      );
      applicationStatus = application.status;
      existingReceipt = application.receipt;
    } catch {
      applicationReadFailed = true;
    }
  }
  const openForApplications = applicationsOpen(detail.application_intake, detail.applications_close_at);
  const applicationEntry = campaignApplicationEntry(
    openForApplications, Boolean(user), creatorReady, viewerRole === "creator" && browseOnly,
  );
  const canSignIn = !accountReadFailed && applicationEntry === "signin" && emailSignInReady();
  const canSignUp = !accountReadFailed && applicationEntry === "signin" && await publicEmailSignupReady();
  const creatorSetupReturn = creatorCampaignOnboardingReturnTo(detail.campaign_id, String(detail.published_version))
    ?? "/onboarding?role=creator";
  let connections: Awaited<ReturnType<typeof listCreatorConnections>> = [];
  if (creatorReady && user && !existingReceipt && openForApplications && !applicationReadFailed) {
    try {
      connections = await withBoardReadTimeout(listCreatorConnections(client, user.id));
    } catch {
      applicationReadFailed = true;
    }
  }
  const media = await getPublicCampaignDetailMedia(publicClient, detail);
  const productURL = safeExternalUrl(detail.shop?.shop_product_url ?? null);
  const videoURL = safeExternalUrl(detail.shop?.product_video_url ?? null);
  const applicationDeadline = futureApplicationDeadline(detail.applications_close_at);
  const examples = detail.examples.map((example) => ({
    ...example, url: safeExternalUrl(example.reference_url),
  })).filter((example) => example.url !== null);

  return <main id={publicRoute ? "main-content" : undefined} tabIndex={publicRoute ? -1 : undefined}
    className={`campaign-detail-backdrop campaign-detail-backdrop--${appearance} ${styles.detailBackdrop}`}>
    <article className={`campaign-detail campaign-detail--${appearance} ${styles.detailCard}`} aria-labelledby="campaign-title">
      <header className="campaign-detail__header">
          <Link href={returnHref} className={styles.backToBoard}>
            <span aria-hidden="true">←</span> Campaigns
          </Link>
        <div className="campaign-detail__brand-row">
          <Link href={`/profiles/${encodeURIComponent(detail.brand_handle)}`} className="campaign-detail__brand">
            <span className="campaign-detail__avatar" aria-hidden="true">
              {media.brandAvatarUrl ? <img src={media.brandAvatarUrl} alt="" />
                : detail.brand_display_name.slice(0, 1).toUpperCase()}
            </span>
            {detail.brand_display_name}
          </Link>
          <span className={`creator-board__type creator-board__type--${detail.campaign_type}`}>
            {kindLabels[detail.campaign_type]}
          </span>
        </div>
        <h1 id="campaign-title">{detail.title || "Campaign"}</h1>
        <p className={`campaign-detail__status ${openForApplications ? styles.openStatus : ""}`}>
          {campaignIntakeLabel(detail.application_intake, detail.applications_close_at)}
          {applicationDeadline && <> · Closes {applicationDeadline.toLocaleDateString()}</>}
        </p>
        {contentReportsPreviewReady() && <ContentSafetyReport userId={user?.id ?? null}
          returnHref={`${campaignBasePath}/${detail.campaign_id}?version=${detail.published_version}`}
          target={{ kind: "campaign", id: detail.campaign_id, version: detail.published_version }} />}
      </header>

      <div className={styles.detailBody}>
        <div className={styles.summaryColumn}>
          <Terms detail={detail} />
        </div>
        <aside className={styles.applicationAside} aria-label="Apply to this campaign">
          {applicationReadFailed
            ? <footer className={`campaign-detail__footer ${styles.applicationPrompt}`} role="alert">
                <strong>Your application details couldn’t load</strong>
                <p>The brief is available. Retry to check your account and application before applying.</p>
                <a className={`campaign-detail__external ${styles.applicationAction}`}
                  href={`${campaignBasePath}/${encodeURIComponent(detail.campaign_id)}?version=${detail.published_version}`}>
                  Retry <span aria-hidden="true">→</span>
                </a>
              </footer>
            : applicationEntry === "unavailable"
            ? <footer className={`campaign-detail__footer ${styles.applicationPrompt}`}>
                <strong>{campaignIntakeLabel(detail.application_intake, detail.applications_close_at)}</strong>
                <p>This campaign isn’t accepting applications right now.</p>
                <Link className={`campaign-detail__external ${styles.applicationAction}`} href={returnHref}>Browse campaigns <span aria-hidden="true">→</span></Link>
              </footer>
            : applicationEntry === "signin"
            ? <footer className={`campaign-detail__footer ${styles.applicationPrompt}`}>
                <span className={styles.applicationMark} aria-hidden="true">↗</span>
                <strong>Interested in this campaign?</strong>
                <p>{canSignIn && canSignUp ? "Sign in to apply, or create a Creator account to get started."
                  : canSignIn ? "Sign in with your Creator account to apply."
                    : canSignUp ? "Create a Creator account to get started."
                      : "Account access isn’t available right now."}</p>
                {canSignIn && <Link className={`campaign-detail__external ${styles.applicationAction}`} href={`/auth?mode=signin&next=${encodeURIComponent(`/campaigns/${detail.campaign_id}?version=${detail.published_version}`)}`}>Sign in <span aria-hidden="true">→</span></Link>}
                {canSignUp && <Link className={`campaign-detail__external ${canSignIn ? styles.applicationSecondaryAction : styles.applicationAction}`} href={`/auth?mode=signup&role=creator&next=${encodeURIComponent(creatorSetupReturn)}`}>Create Creator account</Link>}
              </footer>
            : applicationEntry === "setup"
            ? <footer className={`campaign-detail__footer ${styles.applicationPrompt}`}>
                <span className={styles.applicationMark} aria-hidden="true">↗</span>
                <strong>Complete setup to apply</strong>
                <p>Finish your Creator profile before applying. Any account requirements are listed in this brief.</p>
                <Link className={`campaign-detail__external ${styles.applicationAction}`} href={creatorSetupReturn}>Continue setup <span aria-hidden="true">→</span></Link>
              </footer>
            : applicationEntry === "application" && user
              ? <CampaignApplication detail={detail} connections={connections}
                existingReceipt={existingReceipt}
                existingApplicationState={applicationStatus?.application_state ?? null}
                userId={user.id} latestBriefHref={`${campaignBasePath}/${encodeURIComponent(id)}`}
                dealsReady={creatorDealsPreviewReady()}
                notificationsReady={creatorNotificationsPreviewReady()} />
              : <footer className={`campaign-detail__footer ${styles.applicationPrompt}`}>
                  <span className={styles.applicationMark} aria-hidden="true">↗</span>
                  <strong>Creator account required</strong>
                  <p>Campaign applications are available from a Creator workspace.</p>
                  <Link className={`campaign-detail__external ${styles.applicationAction}`} href="/app">Open workspace <span aria-hidden="true">→</span></Link>
                </footer>}
        </aside>

        <div className={styles.detailGroups}>
          {detail.campaign_type === "tiktok_shop" && <DetailSection title="The product"
            className={`${styles.detailFactPanel} ${styles.widePanel}`}>
            {detail.shop?.product_name && <p>{detail.shop.product_name}</p>}
            {media.shopImageUrls.length > 0 && <div className="campaign-detail__gallery">
              {media.shopImageUrls.map((url, index) => <img key={url} src={url}
                alt={`Product image ${index + 1}`} />)}
            </div>}
            {productURL && <a className="campaign-detail__external" href={productURL}
              target="_blank" rel="noopener noreferrer">View product <span className="visually-hidden">(opens in a new tab)</span></a>}
            {videoURL && <a className="campaign-detail__external" href={videoURL}
              target="_blank" rel="noopener noreferrer">View product video <span className="visually-hidden">(opens in a new tab)</span></a>}
          </DetailSection>}

          {(detail.brief || detail.requirements) && <DetailSection title="The brief"
            className={styles.detailFactPanel}>
            <dl className={styles.factRows}>
              {detail.brief && <DetailRow label="Campaign brief">{detail.brief}</DetailRow>}
              {detail.requirements && <DetailRow label={detail.campaign_type === "meta_ads"
                ? "Campaign goal" : "Requirements"}>{detail.requirements}</DetailRow>}
            </dl>
          </DetailSection>}

          {(detail.account_requirements || detail.required_two_account_platforms.length > 0
            || detail.rights_summary) && <DetailSection title="Account & usage requirements"
              className={styles.detailFactPanel}>
            <dl className={styles.factRows}>
              {detail.account_requirements && <DetailRow label="Accounts">{detail.account_requirements}</DetailRow>}
              {detail.required_two_account_platforms.length > 0 && <DetailRow label="Verified accounts">
                Two distinct verified accounts on {detail.required_two_account_platforms.map((platform) => ({
              tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
              facebook: "Facebook", youtube: "YouTube",
                })[platform]).join(", ")}.
              </DetailRow>}
              {detail.rights_summary && <DetailRow label="Rights & usage">{detail.rights_summary}</DetailRow>}
            </dl>
          </DetailSection>}

          {detail.ugc && <DetailSection title="UGC details"
            className={`${styles.detailFactPanel} ${styles.widePanel}`}>
            <dl className={styles.ugcRows}>
              {detail.ugc.posting_model && <DetailRow label="Posting model">{detail.ugc.posting_model}</DetailRow>}
              {detail.ugc.required_platform && <DetailRow label="Platform">{detail.ugc.required_platform}</DetailRow>}
              {detail.ugc.revision_rounds !== null && <DetailRow label="Revision rounds">{detail.ugc.revision_rounds}</DetailRow>}
              {creatorAccountSetupLabel(detail.ugc.creator_account_setup) &&
                <DetailRow label="Creator account">
                  {creatorAccountSetupLabel(detail.ugc.creator_account_setup)}
                </DetailRow>}
              {detail.ugc.follower_minimum !== null && detail.ugc.follower_minimum !== undefined &&
                <DetailRow label="Minimum followers">
                  {new Intl.NumberFormat("en-US").format(detail.ugc.follower_minimum)}
                </DetailRow>}
              {accountAgeLabel(detail.ugc.account_age_minimum) &&
                <DetailRow label="Minimum account age">
                  {accountAgeLabel(detail.ugc.account_age_minimum)}
                </DetailRow>}
            </dl>
            {detail.ugc.usage_terms && <p className={styles.detailNote}>{detail.ugc.usage_terms}</p>}
          </DetailSection>}

          {detail.meta_ads && <DetailSection title="Meta Ads details"
            className={`${styles.detailFactPanel} ${styles.widePanel}`}>
            <dl className={styles.ugcRows}>
              {detail.meta_ads.creative_scope && <DetailRow label="Creative scope">{detail.meta_ads.creative_scope}</DetailRow>}
              {detail.meta_ads.usage_terms && <DetailRow label="Usage terms">{detail.meta_ads.usage_terms}</DetailRow>}
              {money(detail.meta_ads.planned_ad_budget_minor, detail.meta_ads.ad_budget_currency_code)
                && <DetailRow label="Planned ad budget">{money(detail.meta_ads.planned_ad_budget_minor,
                  detail.meta_ads.ad_budget_currency_code)}</DetailRow>}
            </dl>
          </DetailSection>}

          {examples.length > 0 && <DetailSection title="Examples"
            className={`${styles.detailFactPanel} ${styles.widePanel}`}>
            <ul className="campaign-detail__examples">{examples.map((example) => <li key={example.position}>
              <a href={example.url!} target="_blank" rel="noopener noreferrer">
                Example {example.position} <span className="visually-hidden">(opens in a new tab)</span>
              </a>
              {example.note && <p>{example.note}</p>}
            </li>)}</ul>
          </DetailSection>}
        </div>
      </div>
    </article>
  </main>;
}
