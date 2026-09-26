import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { SiteFooter, SiteHeader } from "@/components/public-shell";
import {
  createAnonymousSupabaseClient,
  getPublishedAvatarUrl,
  getPublishedProfile,
  type PublishedProfile,
} from "@/lib/supabase/public-profiles";

export const dynamic = "force-dynamic";

type PageProps = { params: Promise<{ handle: string }> };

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

function BrandSections({ profile }: { profile: Extract<PublishedProfile, { kind: "brand" }> }) {
  const website = safeExternalUrl(profile.details.website);
  return <div className="public-profile__grid">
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
    <section className="public-profile__panel" aria-labelledby="brand-campaign-title">
      <p className="eyebrow">Partnerships</p>
      <h2 id="brand-campaign-title">Campaign interests</h2>
      <ChipList values={profile.details.campaign_types} />
      {profile.details.partnership_goal && <p className="public-profile__body">{profile.details.partnership_goal}</p>}
    </section>
  </div>;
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

export default async function PublicProfilePage({ params }: PageProps) {
  const { handle } = await params;
  const client = createAnonymousSupabaseClient();
  const profile = await getPublishedProfile(client, handle);
  if (!profile) notFound();
  const avatarUrl = await getPublishedAvatarUrl(client, profile);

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
        </div>
      </header>
      {profile.kind === "creator" ? <CreatorSections profile={profile} /> : <BrandSections profile={profile} />}
    </main>
    <SiteFooter />
  </>;
}
