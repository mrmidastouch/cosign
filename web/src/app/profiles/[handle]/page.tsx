import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { SiteFooter, SiteHeader } from "@/components/public-shell";
import {
  createAnonymousSupabaseClient,
  getPublishedAvatarUrl,
  getPublishedProfile,
  type PublishedProfile,
} from "@/lib/supabase/public-profiles";
import { publicBrandCampaignsPreviewReady } from "@/lib/onboarding-preview-gate";
import { campaignIntakeLabel, futureApplicationDeadline } from "@/lib/campaign-intake";
import {
  getPublicCampaignCardMedia,
  type PublicCampaignCard,
  type PublicCampaignCardMedia,
  type PublicCampaignCursor,
} from "@/lib/supabase/public-campaign-cards";
import { listPublicBrandCampaignCards } from "@/lib/supabase/public-brand-campaigns";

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

function campaignCompensation(card: PublicCampaignCard): string {
  let flat: string | null = null;
  if (card.flat_pay_minor !== null && card.currency_code
      && Number.isSafeInteger(card.flat_pay_minor) && card.flat_pay_minor >= 0) {
    try {
      const formatter = new Intl.NumberFormat(undefined, {
        style: "currency", currency: card.currency_code,
      });
      const digits = formatter.resolvedOptions().maximumFractionDigits ?? 2;
      flat = `${formatter.format(card.flat_pay_minor / (10 ** digits))} flat`;
    } catch {
      flat = null;
    }
  }
  const details = [
    flat,
    card.commission_terms?.trim() || null,
    card.product_terms?.trim() || null,
    card.reimbursement_terms?.trim() || null,
  ].filter((value): value is string => !!value);
  return details.join(" · ") || "Compensation details in the campaign brief.";
}

function BrandCampaignSection({ handle, state }: { handle: string; state: BrandCampaignState }) {
  return <section id="brand-campaigns" className="public-profile__panel" aria-labelledby="brand-campaigns-title">
    <p className="eyebrow">Working together</p>
    <h2 id="brand-campaigns-title">Public campaigns</h2>
    {state.kind === "disabled" && <p className="public-profile__muted">
      Public campaign listings are not available in this preview yet.
    </p>}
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
              <h3><a href={`/board/campaigns/${encodeURIComponent(campaign.campaign_id)}`}>
                {title}
              </a></h3>
              <p className="public-profile__campaign-pay">{campaignCompensation(campaign)}</p>
              {campaign.deliverables_summary &&
                <p className="public-profile__muted">{campaign.deliverables_summary}</p>}
              {deadline && <p className="public-profile__campaign-deadline">
                Applications close {deadline.toLocaleDateString()}
              </p>}
              <a className="public-profile__campaign-action"
                href={`/board/campaigns/${encodeURIComponent(campaign.campaign_id)}`}>
                View campaign
              </a>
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
    .map((value) => ({ value, href: safeExternalUrl(value) }))
    .filter((entry): entry is { value: string; href: string } => entry.href !== null);
  return <div className="public-profile__grid">
    <section className="public-profile__panel" aria-labelledby="profile-work-title">
      <p className="eyebrow">Portfolio</p>
      <h2 id="profile-work-title">Selected work</h2>
      {work.length ? <ul className="public-profile__links">{work.map(({ value, href }, index) =>
        <li key={`${href}-${index}`}><a href={href} target="_blank" rel="noopener noreferrer">
          <span>Work example {index + 1}</span><small>{new URL(href).hostname}</small>
          <span className="visually-hidden">: {value} (opens in a new tab)</span>
        </a></li>,
      )}</ul> : <p className="public-profile__muted">No public work links yet.</p>}
    </section>
    <div className="public-profile__stack">
      {profile.details.featured_accounts.length > 0 && <section className="public-profile__panel"
        aria-labelledby="profile-featured-accounts-title">
        <p className="eyebrow">Verified accounts</p>
        <h2 id="profile-featured-accounts-title">Featured accounts</h2>
        <ul className="public-profile__chips public-profile__social-accounts">
          {profile.details.featured_accounts.map((account, index) => <li key={`${account.platform}-${account.display_handle ?? "verified"}-${index}`}>
            <strong>{socialPlatformLabels[account.platform] ?? account.platform}</strong>
            {account.display_handle && <span>{account.display_handle}</span>}
          </li>)}
        </ul>
      </section>}
      <section className="public-profile__panel" aria-labelledby="profile-signature-title">
        <p className="eyebrow">Creative Signature</p>
        <h2 id="profile-signature-title">How they create</h2>
        <ChipList values={profile.details.creative_signature} />
      </section>
      <section className="public-profile__panel" aria-labelledby="profile-niches-title">
        <p className="eyebrow">Focus</p>
        <h2 id="profile-niches-title">Niches & campaigns</h2>
        <ChipList values={profile.details.niches} />
        <h3>Interested in</h3>
        <ChipList values={profile.details.campaign_types} />
      </section>
    </div>
  </div>;
}

function BrandSections({ profile, campaigns }: {
  profile: Extract<PublishedProfile, { kind: "brand" }>;
  campaigns: BrandCampaignState;
}) {
  const website = safeExternalUrl(profile.details.website);
  return <>
    <div className="public-profile__grid">
      <section className="public-profile__panel" aria-labelledby="brand-about-title">
        <p className="eyebrow">About the brand</p>
        <h2 id="brand-about-title">The business</h2>
        {profile.details.about && <p className="public-profile__body">{profile.details.about}</p>}
        <dl className="public-profile__facts">
          <div><dt>Industry</dt><dd>{profile.details.industry}</dd></div>
          <div><dt>Years in business</dt><dd>{profile.details.years_in_business}</dd></div>
        </dl>
        {website && <a className="public-profile__website" href={website} target="_blank" rel="noopener noreferrer">
          Visit website <span className="visually-hidden">(opens in a new tab)</span>
        </a>}
      </section>
      <section className="public-profile__panel" aria-labelledby="brand-interests-title">
        <p className="eyebrow">Partnerships</p>
        <h2 id="brand-interests-title">Campaign interests</h2>
        <ChipList values={profile.details.campaign_types} />
        {profile.details.partnership_goal && <p className="public-profile__body">{profile.details.partnership_goal}</p>}
      </section>
    </div>
    <div className="public-profile__grid">
      <BrandCampaignSection handle={profile.handle} state={campaigns} />
      <section className="public-profile__panel" aria-labelledby="brand-trust-title">
        <p className="eyebrow">Trust</p>
        <h2 id="brand-trust-title">Feedback &amp; trust</h2>
        <p className="public-profile__muted">
          Verified Brand feedback is not available in Cosign yet, so no rating is shown.
        </p>
      </section>
    </div>
  </>;
}

export async function generateMetadata({ params }: PageProps): Promise<Metadata> {
  const { handle } = await params;
  const client = createAnonymousSupabaseClient();
  const profile = await getPublishedProfile(client, handle);
  if (!profile) return { title: "Profile unavailable | Cosign", robots: { index: false } };
  const title = `${profile.display_name} | Cosign`;
  const description = profile.bio ?? `${profile.display_name} on Cosign.`;
  return { title, description, robots: { index: true, follow: true } };
}

export default async function PublicProfilePage({ params, searchParams }: PageProps) {
  const { handle } = await params;
  const search = await searchParams;
  const client = createAnonymousSupabaseClient();
  const profile = await getPublishedProfile(client, handle);
  if (!profile) notFound();
  const avatarUrl = await getPublishedAvatarUrl(client, profile);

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
    <main id="main-content" tabIndex={-1} className="public-profile">
      <header className="public-profile__hero">
        <div className="public-profile__avatar" aria-hidden="true">
          {avatarUrl ? <img src={avatarUrl} alt="" /> : <span>{profile.display_name.slice(0, 1).toUpperCase()}</span>}
        </div>
        <div>
          <p className="eyebrow">{profile.kind === "creator" ? "Creator profile" : "Brand profile"}</p>
          <h1>{profile.display_name}</h1>
          <p className="public-profile__handle">@{profile.handle}</p>
          {profile.bio && <p className="public-profile__bio">{profile.bio}</p>}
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
