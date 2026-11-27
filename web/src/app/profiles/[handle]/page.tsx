import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { ContentSafetyReport } from "@/components/support/content-safety-report";
import styles from "../public-profile.module.css";
import {
  createAnonymousSupabaseClient,
  getPublishedAvatarUrl,
  getPublishedProfile,
  type PublishedProfile,
} from "@/lib/supabase/public-profiles";
import { contentReportsPreviewReady, dealReviewsPreviewReady, publicBrandCampaignsPreviewReady } from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { getPublishedCreatorRating } from "@/lib/supabase/deal-reviews";
import { campaignIntakeLabel, futureApplicationDeadline } from "@/lib/campaign-intake";
import {
  getPublicCampaignCardMedia,
  type PublicCampaignCard,
  type PublicCampaignCardMedia,
  type PublicCampaignCursor,
} from "@/lib/supabase/public-campaign-cards";
import { listPublicBrandCampaignCards } from "@/lib/supabase/public-brand-campaigns";
import { formatMinorCurrency } from "@/lib/money-format.mjs";
import { createPublicMetadata } from "@/lib/public-seo";

export const dynamic = "force-dynamic";

type PageProps = {
  params: Promise<{ handle: string }>;
  searchParams: Promise<{ before_at?: string | string[]; before_id?: string | string[] }>;
};
type PublicBrandCampaign = PublicCampaignCard & PublicCampaignCardMedia;
type BrandCampaignState =
  | { kind: "disabled" }
  | { kind: "failed"; retryHref: string }
  | { kind: "loaded"; cards: PublicBrandCampaign[]; nextCursor: PublicCampaignCursor | null; hasPrevious: boolean };

const campaignLabels: Record<string, string> = {
  tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads",
};
const socialPlatformLabels: Record<string, string> = {
  tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
  facebook: "Facebook", youtube: "YouTube",
};

function safeExternalUrl(value: string | null): string | null {
  if (!value) return null;
  try {
    const url = new URL(value);
    return (url.protocol === "https:" || url.protocol === "http:") && url.hostname
      ? url.href : null;
  } catch {
    return null;
  }
}

function ChipList({ values }: { values: string[] }) {
  if (values.length === 0) return null;
  return <ul className="public-profile__chips">{values.map((value) =>
    <li key={value}>{campaignLabels[value] ?? value}</li>,
  )}</ul>;
}

function campaignCursorFromSearch(query: Awaited<PageProps["searchParams"]>): PublicCampaignCursor | undefined {
  if (query.before_at === undefined && query.before_id === undefined) return undefined;
  if (typeof query.before_at !== "string" || typeof query.before_id !== "string"
      || !Number.isFinite(Date.parse(query.before_at))
      || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
        .test(query.before_id)) return undefined;
  return {
    publishedAt: query.before_at,
    campaignId: query.before_id,
  };
}

function campaignPageHref(handle: string, cursor?: PublicCampaignCursor): string {
  const query = new URLSearchParams();
  if (cursor?.publishedAt && cursor.campaignId) {
    query.set("before_at", cursor.publishedAt);
    query.set("before_id", cursor.campaignId);
  }
  const search = query.toString();
  return `/profiles/${encodeURIComponent(handle)}${search ? `?${search}` : ""}#brand-campaigns`;
}

function campaignCompensation(card: PublicCampaignCard): string | null {
  const flatAmount = formatMinorCurrency(card.flat_pay_minor, card.currency_code);
  const flat = flatAmount ? `${flatAmount} flat` : null;
  const details = [
    flat,
    card.commission_terms?.trim() || null,
    card.product_terms?.trim() || null,
    card.reimbursement_terms?.trim() || null,
  ].filter((value): value is string => !!value);
  return details.join(" · ") || null;
}

function BrandCampaignSection({ handle, state }: { handle: string; state: BrandCampaignState }) {
  if (state.kind === "disabled") return null;
  return <section id="brand-campaigns" className="public-profile__panel" aria-labelledby="brand-campaigns-title">
    <h2 id="brand-campaigns-title">Public campaigns</h2>
    {state.kind === "failed" && <div className="public-profile__campaign-error" role="alert">
      <p>Public campaigns could not be loaded.</p>
      <a href={state.retryHref}>Retry</a>
    </div>}
    {state.kind === "loaded" && state.cards.length === 0 && <div className="public-profile__muted">
      <p>{state.hasPrevious
        ? "There are no older public campaigns on this page."
        : "This Brand has no published public campaigns yet."}</p>
      {state.hasPrevious && <a className="public-profile__campaign-action" href={campaignPageHref(handle)}>
        See latest campaigns
      </a>}
    </div>}
    {state.kind === "loaded" && state.cards.length > 0 && <>
      <ul className="public-profile__campaign-list">
        {state.cards.map((campaign) => {
          const title = campaign.title || "Campaign";
          const deadline = futureApplicationDeadline(campaign.applications_close_at);
          const compensation = campaignCompensation(campaign);
          return <li key={campaign.campaign_id}>
            <article className="public-profile__campaign">
              <div className="public-profile__campaign-head">
                <span className={`creator-board__type creator-board__type--${campaign.campaign_type}`}>
                  {campaignLabels[campaign.campaign_type] ?? campaign.campaign_type}
                </span>
                <span>{campaignIntakeLabel(campaign.application_intake, campaign.applications_close_at)}</span>
              </div>
              {campaign.shopImageUrl && <img className="public-profile__campaign-image"
                src={campaign.shopImageUrl} alt={`${title} product`} />}
              <h3><a href={`/campaigns/${encodeURIComponent(campaign.campaign_id)}?version=${campaign.published_version}`}>
                {title}
              </a></h3>
              {compensation && <p className="public-profile__campaign-pay">{compensation}</p>}
              {campaign.deliverables_summary &&
                <p className="public-profile__muted">{campaign.deliverables_summary}</p>}
              {deadline && <p className="public-profile__campaign-deadline">
                Applications close {deadline.toLocaleDateString()}
              </p>}
            </article>
          </li>;
        })}
      </ul>
      {(state.hasPrevious || state.nextCursor) && <nav className="public-profile__campaign-pages"
        aria-label="Brand campaign pages">
        {state.hasPrevious && <a href={campaignPageHref(handle)}>Newest campaigns</a>}
        {state.nextCursor && <a href={campaignPageHref(handle, state.nextCursor)}>More campaigns</a>}
      </nav>}
    </>}
  </section>;
}

function CreatorSections({ profile }: { profile: Extract<PublishedProfile, { kind: "creator" }> }) {
  const work = profile.details.work_example_urls
    .map((value) => ({ href: safeExternalUrl(value) }))
    .filter((entry): entry is { href: string } => entry.href !== null);
  const experience = profile.details.experience.trim();
  const hasCreativeDetails = profile.details.featured_accounts.length > 0
    || profile.details.creative_signature.length > 0
    || profile.details.niches.length > 0
    || profile.details.campaign_types.length > 0;

  const hasWrittenProfileContent = work.length > 0 || !!experience;
  if (!hasWrittenProfileContent && !hasCreativeDetails) return null;

  return <div className={`public-profile__grid public-profile__creator-grid${hasCreativeDetails && hasWrittenProfileContent ? "" : " public-profile__single-grid"}`}>
    {hasWrittenProfileContent && <div className="public-profile__stack">
      {work.length > 0 && <section className="public-profile__panel" aria-labelledby="profile-work-title">
        <h2 id="profile-work-title">Selected work</h2>
        <ul className="public-profile__links">{work.map(({ href }, index) => {
          const host = new URL(href).hostname;
          return <li key={`${href}-${index}`}><a href={href} target="_blank" rel="noopener noreferrer"
            aria-label={`Open portfolio example ${index + 1} on ${host} (opens in a new tab)`}>
            <span>Portfolio example {index + 1}</span><small>{host}</small>
          </a></li>;
        })}</ul>
      </section>}
      {experience && <section className="public-profile__panel" aria-labelledby="profile-experience-title">
        <h2 id="profile-experience-title">Creator background</h2>
        <p className="public-profile__body">{experience}</p>
      </section>}
    </div>}
    {hasCreativeDetails && <section className="public-profile__panel" aria-labelledby="profile-focus-title">
      <h2 id="profile-focus-title">Creative focus</h2>
      {profile.details.featured_accounts.length > 0 && <div className="public-profile__tag-group">
        <h3 id="profile-featured-accounts-title">Verified accounts</h3>
        <ul className="public-profile__chips public-profile__social-accounts">
          {profile.details.featured_accounts.map((account, index) => <li key={`${account.platform}-${account.display_handle ?? "verified"}-${index}`}>
            <strong>{socialPlatformLabels[account.platform] ?? account.platform}</strong>
            {account.display_handle
              ? <span>{account.display_handle}</span>
              : account.platform === "tiktok" && account.provider_display_name
                ? <span>Display name: {account.provider_display_name}</span>
                : null}
          </li>)}
        </ul>
      </div>}
      {profile.details.creative_signature.length > 0 && <div className="public-profile__tag-group">
        <h3 id="profile-signature-title">Creative style</h3>
        <ChipList values={profile.details.creative_signature} />
      </div>}
      {profile.details.niches.length > 0 && <div className="public-profile__tag-group">
        <h3 id="profile-niches-title">Niches</h3>
        <ChipList values={profile.details.niches} />
      </div>}
      {profile.details.campaign_types.length > 0 && <div className="public-profile__tag-group">
        <h3 id="profile-campaign-types-title">Campaigns</h3>
        <ChipList values={profile.details.campaign_types} />
      </div>}
    </section>}
  </div>;
}

function BrandSections({ profile, campaigns }: {
  profile: Extract<PublishedProfile, { kind: "brand" }>;
  campaigns: BrandCampaignState;
}) {
  const website = safeExternalUrl(profile.details.website);
  const hasPartnershipInfo = profile.details.campaign_types.length > 0
    || !!profile.details.partnership_goal?.trim();
  return <>
    <div className={`public-profile__grid${hasPartnershipInfo ? "" : " public-profile__single-grid"}`}>
      <section className="public-profile__panel" aria-labelledby="brand-about-title">
        <h2 id="brand-about-title">About the brand</h2>
        {profile.details.about && <p className="public-profile__body">{profile.details.about}</p>}
        <dl className="public-profile__facts">
          <div><dt>Industry</dt><dd>{profile.details.industry}</dd></div>
          <div><dt>Years in business</dt><dd>{profile.details.years_in_business}</dd></div>
        </dl>
        {website && <a className="public-profile__website" href={website} target="_blank" rel="noopener noreferrer">
          Visit website <span className="visually-hidden">(opens in a new tab)</span>
        </a>}
      </section>
      {hasPartnershipInfo && <section className="public-profile__panel" aria-labelledby="brand-interests-title">
        <h2 id="brand-interests-title">Campaign interests</h2>
        <ChipList values={profile.details.campaign_types} />
        {profile.details.partnership_goal && <p className="public-profile__body">{profile.details.partnership_goal}</p>}
      </section>}
    </div>
    {campaigns.kind !== "disabled" && <div className="public-profile__grid public-profile__single-grid">
      <BrandCampaignSection handle={profile.handle} state={campaigns} />
    </div>}
  </>;
}

function ProfileUnavailablePage({ retryHref }: { retryHref: string }) {
  return <>
    <SiteHeader />
    <main id="main-content" tabIndex={-1}
      className={`public-profile ${styles.profile} ${styles.unavailable}`}>
      <section aria-labelledby="profile-unavailable-title" role="alert">
        <h1 id="profile-unavailable-title">Profile unavailable</h1>
        <p>This profile can’t be loaded right now. Check your connection and try again.</p>
        <div className={styles.unavailableActions}>
          <a href={retryHref}>Try again</a>
          <a href="/">Back to Cosign</a>
        </div>
      </section>
    </main>
    <SiteFooter />
  </>;
}

export async function generateMetadata({ params }: PageProps): Promise<Metadata> {
  const { handle } = await params;
  try {
    const client = createAnonymousSupabaseClient();
    const profile = await getPublishedProfile(client, handle);
    if (!profile) return { title: "Profile unavailable | Cosign", robots: { index: false } };
    const title = `${profile.display_name} | Cosign`;
    const description = profile.bio ?? `${profile.display_name} on Cosign.`;
    return {
      ...createPublicMetadata(title, description, `/profiles/${encodeURIComponent(profile.handle)}`),
      robots: { index: true, follow: true },
    };
  } catch {
    return { title: "Profile unavailable | Cosign", robots: { index: false } };
  }
}

export default async function PublicProfilePage({ params, searchParams }: PageProps) {
  const { handle } = await params;
  const search = await searchParams;
  let client: ReturnType<typeof createAnonymousSupabaseClient>;
  let profile: PublishedProfile | null;
  try {
    client = createAnonymousSupabaseClient();
    profile = await getPublishedProfile(client, handle);
  } catch {
    const cursor = campaignCursorFromSearch(search);
    const retryHref = cursor ? campaignPageHref(handle, cursor) : `/profiles/${encodeURIComponent(handle)}`;
    return <ProfileUnavailablePage retryHref={retryHref} />;
  }
  if (!profile) notFound();
  // Handles are globally unique without regard to case. Once the exact
  // case-insensitive match is known, keep shared profile URLs canonical and
  // preserve Brand campaign pagination when normalizing the path.
  if (handle !== profile.handle) {
    const cursor = profile.kind === "brand" ? campaignCursorFromSearch(search) : undefined;
    redirect(cursor
      ? campaignPageHref(profile.handle, cursor)
      : `/profiles/${encodeURIComponent(profile.handle)}`);
  }
  const reportsReady = contentReportsPreviewReady();
  const [avatarUrl, rating, reportUser] = await Promise.all([
    getPublishedAvatarUrl(client, profile),
    profile.kind === "creator" && dealReviewsPreviewReady()
      ? getPublishedCreatorRating(client, profile.id).catch(() => null) : null,
    reportsReady ? createServerSupabaseClient().then((viewer) => viewer.auth.getUser())
      .then(({ data, error }) => error ? null : data.user?.id ?? null).catch(() => null) : null,
  ]);

  let brandCampaigns: BrandCampaignState | null = null;
  if (profile.kind === "brand") {
    const cursor = campaignCursorFromSearch(search);
    if (!publicBrandCampaignsPreviewReady()) {
      brandCampaigns = { kind: "disabled" };
    } else {
      try {
        const page = await listPublicBrandCampaignCards(client, profile.handle, { before: cursor });
        const cards = await Promise.all(page.cards.map(async (campaign) => ({
          ...campaign,
          ...await getPublicCampaignCardMedia(client, campaign, { brandAvatarUrl: avatarUrl }),
        })));
        brandCampaigns = {
          kind: "loaded", cards, nextCursor: page.nextCursor,
          hasPrevious: !!cursor?.publishedAt && !!cursor.campaignId,
        };
      } catch {
        brandCampaigns = {
          kind: "failed",
          retryHref: campaignPageHref(profile.handle, cursor),
        };
      }
    }
  }

  return <>
    <SiteHeader />
    <main id="main-content" tabIndex={-1} className={`public-profile ${styles.profile}`}
      data-profile-kind={profile.kind}>
      <header className="public-profile__hero">
        <div className="public-profile__avatar" aria-hidden="true">
          {avatarUrl ? <img src={avatarUrl} alt="" /> : <span>{profile.display_name.slice(0, 1).toUpperCase()}</span>}
        </div>
        <div>
          <h1>{profile.display_name}</h1>
          <p className="public-profile__handle">@{profile.handle}</p>
          {rating && <p className={styles.creatorRating}>
            <strong>{rating.average.toFixed(1)} / 5</strong>
            {" · "}{rating.count} Brand {rating.count === 1 ? "rating" : "ratings"}
          </p>}
          {profile.bio && <p className="public-profile__bio">{profile.bio}</p>}
          {reportsReady && <ContentSafetyReport userId={reportUser}
            returnHref={`/profiles/${encodeURIComponent(profile.handle)}`}
            target={{ kind: "profile", id: profile.id }} />}
          {profile.kind === "brand" && brandCampaigns?.kind === "loaded"
              && brandCampaigns.cards.length > 0 && <a className="public-profile__view-campaigns"
                href="#brand-campaigns">View campaigns</a>}
        </div>
      </header>
      {profile.kind === "creator" ? <CreatorSections profile={profile} />
        : <BrandSections profile={profile} campaigns={brandCampaigns ?? { kind: "disabled" }} />}
    </main>
    <SiteFooter />
  </>;
}
