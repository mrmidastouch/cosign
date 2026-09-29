import Link from "next/link";
import type { BrandCampaignSummary } from "@/lib/supabase/brand-campaign-summaries";
import type { DiscoverableCreator } from "@/lib/supabase/brand-creator-discovery";
import type { CreatorDealCard } from "@/lib/supabase/creator-deals";
import type { PublicCampaignCard } from "@/lib/supabase/public-campaign-cards";
import { brandDeskPriorities, creatorDeskNextStep, deskRetryTarget } from "@/lib/desks/desk-model";
import { CreatorDeskGreeting } from "./creator-greeting";
import { DeskNavigation } from "./desk-navigation";
import { formatMinorCurrency } from "@/lib/money-format.mjs";

const campaignKind: Record<PublicCampaignCard["campaign_type"], string> = {
  tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads",
};
const dealKind: Record<CreatorDealCard["campaign_type"], string> = campaignKind;
const dealStage: Record<CreatorDealCard["deal_stage"], string> = {
  accepted_or_outreach: "Accepted",
  contract_pending: "Contract being prepared",
  signed_pre_start: "Signed · Before start",
  in_progress: "In progress",
  creator_marked_complete: "Awaiting Brand review",
  brand_dispute: "Completion under review",
  approved: "Approved",
  payment_due: "Payment update",
  payment_in_progress: "Payment in progress",
  completed: "Completed",
  read_only_archive: "Archived",
};
const brandCampaignKind: Record<BrandCampaignSummary["campaign_type"], string> = campaignKind;
const brandCampaignState: Record<BrandCampaignSummary["campaign_state"], string> = {
  draft: "Draft", pending_checks: "Pending checks", published: "Published",
  paused: "Paused", filled_or_closed: "Filled or closed", archived: "Archived",
  removed: "Removed",
};

function formatCampaignPay(card: PublicCampaignCard): string | null {
  return formatMinorCurrency(card.flat_pay_minor, card.currency_code);
}

function DeskRetryForm({ role, workspaceId, primary = false }: {
  role: "creator" | "brand"; workspaceId?: string; primary?: boolean;
}) {
  const target = deskRetryTarget(role, workspaceId);
  return <form action={target.action} method="get">
    {target.workspaceId && <input type="hidden" name="workspace" value={target.workspaceId}/>}
    <button className={primary ? "onboarding-start__primary" : undefined} type="submit">Try again</button>
  </form>;
}

function RetryPanel({ title, role, workspaceId }: {
  title: string; role: "creator" | "brand"; workspaceId?: string;
}) {
  return <div className="desk-state" role="alert">
    <p>{title}</p>
    <DeskRetryForm role={role} workspaceId={workspaceId}/>
  </div>;
}

function UnavailablePanel({ title, detail }: { title: string; detail: string }) {
  return <div className="desk-unavailable"><strong>{title}</strong><p>{detail}</p></div>;
}

function DiscordSupportAction() {
  return <a href="https://discord.gg/GXcPAjk84h" target="_blank" rel="noopener noreferrer">
    Join Cosign on Discord <span aria-hidden="true">↗</span>
  </a>;
}

function ProfileEditLink({ role, name, href, avatarUrl }: {
  role: "creator" | "brand"; name: string; href: string; avatarUrl: string | null;
}) {
  return <Link className="role-desk__profile-action" href={href}
    aria-label={`Edit your ${role === "creator" ? "Creator" : "Brand"} profile`}>
    <span className="role-desk__profile-avatar" aria-hidden="true">
      {avatarUrl ? <img src={avatarUrl} alt=""/> : (name.trim()[0]?.toUpperCase() || (role === "creator" ? "C" : "B"))}
    </span>
    <span>Edit profile</span>
  </Link>;
}

export function DeskEntryFailure({ role, appearance, workspaceId }: {
  role: "creator" | "brand";
  appearance: "light" | "dark" | "system";
  workspaceId?: string;
}) {
  const label = role === "creator" ? "Creator" : "Brand";
  return <div className={`role-desk role-desk--${appearance}`}>
    <main className="desk-workspace-chooser" role="alert">
      <p className="role-desk__eyebrow">{label} Desk</p>
      <h1>Your Desk could not load.</h1>
      <p>Your account and workspace were not changed. Reload to check the current server state.</p>
      <DeskRetryForm role={role} workspaceId={workspaceId} primary/>
    </main>
  </div>;
}

export function CreatorDeskView({ name, deals, campaigns, unreadCount,
  dealLoadFailed, campaignLoadFailed, profileLoadFailed, notificationLoadFailed,
  ready, avatarUrl = null, appearance }: {
  appearance: "light" | "dark" | "system";
  name: string;
  deals: CreatorDealCard[];
  campaigns: PublicCampaignCard[];
  unreadCount: number | null;
  dealLoadFailed: boolean;
  campaignLoadFailed: boolean;
  profileLoadFailed: boolean;
  notificationLoadFailed: boolean;
  avatarUrl?: string | null;
  ready: { board: boolean; deals: boolean; workspace: boolean; notifications: boolean; community: boolean; support: boolean };
}) {
  const next = creatorDeskNextStep(deals, {
    boardReady: ready.board, dealsReady: ready.deals, workspaceReady: ready.workspace,
  });
  const currentDeals = deals.filter((deal) => !["completed", "read_only_archive"].includes(deal.deal_stage));
  return <div className={`role-desk role-desk--creator role-desk--${appearance}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator</span>
      <ProfileEditLink role="creator" name={name} href="/app/creator/profile/edit" avatarUrl={avatarUrl}/>
      {ready.notifications && (notificationLoadFailed
        ? <span className="role-desk__notice" role="status">Notifications unavailable</span>
        : <Link className="role-desk__bell" href="/notifications" aria-label={unreadCount
          ? `${unreadCount} unread notifications` : "Notifications"}>
          <span aria-hidden="true">♧</span>{unreadCount ? <b>{unreadCount}</b> : null}
        </Link>)}
    </header>
    <main className="role-desk__main">
      {profileLoadFailed
        ? <div className="desk-profile-error" role="status">Your profile name could not load. <form action="" method="get"><button type="submit">Retry</button></form></div>
        : <CreatorDeskGreeting name={name || "Creator"}/>}

      <section className="creator-desk__earnings" aria-labelledby="creator-earnings-heading">
        <div className="creator-desk__earnings-top">
          <div><p className="role-desk__eyebrow">Creator overview</p><h2 id="creator-earnings-heading">Earnings</h2></div>
          <span className="creator-desk__on-file">NOT CONNECTED</span>
        </div>
        <p className="creator-desk__earnings-value">Not available yet</p>
        <p className="creator-desk__earnings-note">Wallet and payout records will appear here when payment services are ready.</p>
        <div className="creator-desk__facts">
          <div><strong>{dealLoadFailed ? "—" : currentDeals.length}</strong><span>Open deals shown{dealLoadFailed ? " · unavailable" : ""}</span></div>
          <div><strong>{campaignLoadFailed ? "—" : campaigns.length}</strong><span>Recent opportunities{campaignLoadFailed ? " · unavailable" : ""}</span></div>
        </div>
      </section>

      <section className="creator-desk__next" aria-labelledby="creator-next-heading">
        <div className="creator-desk__sparkle" aria-hidden="true">✦</div>
        <div><p className="role-desk__eyebrow">Your next small win</p><h2 id="creator-next-heading">{next.title}</h2><p>{next.detail}</p></div>
        {next.href && <Link href={next.href} aria-label={`Open: ${next.title}`}>›</Link>}
      </section>

      <section className="role-desk__section" aria-labelledby="creator-work-heading">
        <div className="role-desk__section-title"><div><p className="role-desk__eyebrow">Your current priorities</p><h2 id="creator-work-heading">Open work</h2></div>
          {ready.deals && <Link href="/deals">All deals</Link>}</div>
        {dealLoadFailed ? <RetryPanel title="Your work could not load." role="creator"/> : currentDeals.length === 0
          ? <div className="desk-empty"><h3>No open deals yet</h3><p>When a Brand accepts your application or reaches out, your work will appear here.</p></div>
          : <div className="role-desk__cards">{currentDeals.slice(0, 3).map((deal) => {
              const href = ready.workspace ? `/deals/${deal.deal_id}` : ready.deals ? "/deals" : null;
              return <article className="creator-desk__deal" key={deal.deal_id}>
                <div className="role-desk__card-heading"><div className={`role-desk__type role-desk__type--${deal.campaign_type}`}>{dealKind[deal.campaign_type]}</div><span>{dealStage[deal.deal_stage]}</span></div>
                <h3>{deal.title || "Campaign"}</h3><p>With {deal.brand_display_name}</p>
                {href && <Link href={href}>Open work <span aria-hidden="true">→</span></Link>}
              </article>;
            })}</div>}
      </section>

      <section className="role-desk__section" aria-labelledby="creator-campaigns-heading">
        <div className="role-desk__section-title"><div><p className="role-desk__eyebrow">TikTok Shop · UGC · Meta Ads</p><h2 id="creator-campaigns-heading">Open postings</h2></div>
          {ready.board && <Link href="/board">Browse Board</Link>}</div>
        {campaignLoadFailed ? <RetryPanel title="Current campaign postings could not load." role="creator"/> : campaigns.length === 0
          ? <div className="desk-empty"><h3>No current postings</h3><p>New public opportunities will appear here when Brands publish them.</p></div>
          : <div className="role-desk__cards">{campaigns.slice(0, 3).map((campaign) => {
              const pay = formatCampaignPay(campaign);
              return <article className="creator-desk__campaign" key={campaign.campaign_id}>
                <div className="role-desk__card-heading"><span>{campaign.brand_display_name}</span><div className={`role-desk__type role-desk__type--${campaign.campaign_type}`}>{campaignKind[campaign.campaign_type]}</div></div>
                <h3>{campaign.title || "Campaign"}</h3>
                <p>{campaign.deliverables_summary || "Review the campaign brief for deliverables and terms."}</p>
                {pay && <strong className="creator-desk__pay">{pay} flat</strong>}
                {ready.board && <Link href={`/board/campaigns/${campaign.campaign_id}`}>View posting <span aria-hidden="true">→</span></Link>}
              </article>;
            })}</div>}
      </section>

      <section className="role-desk__section creator-desk__money" aria-labelledby="creator-services-heading">
        <div><p className="role-desk__eyebrow">Coming later</p><h2 id="creator-services-heading">Wallet and verified analytics</h2></div>
        <UnavailablePanel title="These services are not connected yet." detail="Cosign will show payment records and provider-verified performance once the processor and social platform integrations are approved and tested."/>
      </section>
      <section className="role-desk__section desk-support-entry" aria-labelledby="creator-support-heading">
        <div><p className="role-desk__eyebrow">Account help</p><h2 id="creator-support-heading">Need a hand?</h2></div>
        <p>Join Cosign on Discord for support. Do not post passwords, payment details, private messages, or confidential campaign information in public channels.</p>
        <div className="desk-support-entry__actions">
          <DiscordSupportAction/>
          {ready.support && <>
            <Link href="/app/support">Private support ticket</Link>
            <Link href="/app/support?mode=bug">Report a bug</Link>
          </>}
        </div>
      </section>
    </main>
    <DeskNavigation role="creator" current="Desk" ready={{ Desk: true, Board: ready.board, Deals: ready.deals, Community: ready.community }}/>
  </div>;
}

export function BrandDeskView({ brandName, workspaceId, campaigns, creators, creatorPortraits,
  unreadCount, campaignLoadFailed, creatorLoadFailed, notificationLoadFailed,
  ready, avatarUrl = null, appearance }: {
  appearance: "light" | "dark" | "system";
  brandName: string;
  workspaceId: string;
  campaigns: BrandCampaignSummary[];
  creators: DiscoverableCreator[];
  creatorPortraits: Record<string, string>;
  unreadCount: number | null;
  campaignLoadFailed: boolean;
  creatorLoadFailed: boolean;
  notificationLoadFailed: boolean;
  avatarUrl?: string | null;
  ready: { campaigns: boolean; creators: boolean; inbox: boolean; contracts: boolean; notifications: boolean; applicantLinks: boolean; support: boolean };
}) {
  const priorities = brandDeskPriorities(campaigns);
  const counts = Object.fromEntries(Object.keys(brandCampaignKind).map((kind) => [
    kind, campaigns.filter((campaign) => campaign.campaign_type === kind).length,
  ])) as Record<BrandCampaignSummary["campaign_type"], number>;
  const workspaceQuery = `workspace=${encodeURIComponent(workspaceId)}`;
  const activeCampaignCount = campaigns.filter((campaign) =>
    campaign.campaign_state === "published" || campaign.campaign_state === "paused").length;
  const pendingApplicationCount = campaigns.reduce((sum, campaign) => sum + campaign.pending_review_count, 0);
  return <div className={`role-desk role-desk--brand role-desk--${appearance}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span className="role-desk__role">{brandName}</span>
      <ProfileEditLink role="brand" name={brandName}
        href={`/app/brand/profile/edit?workspace=${encodeURIComponent(workspaceId)}`} avatarUrl={avatarUrl}/>
      {ready.notifications && (notificationLoadFailed
        ? <span className="role-desk__notice" role="status">Notifications unavailable</span>
        : <Link className="role-desk__bell" href={`/brand/notifications?${workspaceQuery}`} aria-label={unreadCount
          ? `${unreadCount} unread notifications` : "Notifications"}>
          <span aria-hidden="true">♧</span>{unreadCount ? <b>{unreadCount}</b> : null}
        </Link>)}
    </header>
    <main className="role-desk__main">
      <p className="role-desk__date">Brand overview</p>
      <h1>{brandName}</h1>
      <section className="brand-desk__performance" aria-labelledby="brand-performance-heading">
        <div className="role-desk__section-title"><div><p className="role-desk__eyebrow">Campaign portfolio</p><h2 id="brand-performance-heading">Performance by deal type</h2></div>
          {ready.campaigns && <Link href={`/brand/campaigns?${workspaceQuery}`}>Manage campaigns</Link>}</div>
        <div className="brand-desk__types" aria-label="Recent campaigns by deal type">
          {(Object.entries(brandCampaignKind) as [BrandCampaignSummary["campaign_type"], string][]).map(([kind, label]) =>
            <div className={`brand-desk__type brand-desk__type--${kind}`} key={kind}><span>{label}</span><strong>{campaignLoadFailed ? "—" : counts[kind]}</strong></div>)}
        </div>
        {!campaignLoadFailed && <p className="brand-desk__scope">Counts include the {campaigns.length} most recently updated campaigns available to this workspace.</p>}
        <UnavailablePanel title="Sales and creator performance metrics are not connected yet." detail="GMV, videos, and ROAS will appear here only after approved analytics providers supply verified data."/>
      </section>

      <section className="role-desk__section" aria-labelledby="brand-overview-heading">
        <div className="role-desk__section-title"><div><p className="role-desk__eyebrow">Current priorities</p><h2 id="brand-overview-heading">Brand overview</h2></div>
          {ready.creators && <Link href={`/brand/creators?${workspaceQuery}`}>Explore creators</Link>}</div>
        {campaignLoadFailed ? <RetryPanel title="Campaign summaries could not load."
          role="brand" workspaceId={workspaceId}/> :
          <div className="brand-desk__overview">
            <div><strong>{activeCampaignCount}</strong><span>Published or paused campaigns in this view</span></div>
            <div><strong>{pendingApplicationCount}</strong><span>Applications awaiting review in this view</span></div>
          </div>}
        {campaignLoadFailed ? null : priorities.length === 0
          ? <div className="desk-empty"><h3>Nothing needs attention right now</h3><p>New applications and campaign setup tasks will appear here.</p></div>
          : <div className="role-desk__cards brand-desk__priorities">{priorities.map(({ campaign, title, detail, destination }) => {
              const href = destination === "applicants" && ready.applicantLinks
                ? `/brand/campaigns/${campaign.campaign_id}/applicants?${workspaceQuery}`
                : ready.campaigns ? `/brand/campaigns?${workspaceQuery}` : null;
              return <article className="brand-desk__priority" key={campaign.campaign_id}>
                <div className="role-desk__card-heading"><div className={`role-desk__type role-desk__type--${campaign.campaign_type}`}>{brandCampaignKind[campaign.campaign_type]}</div><span>{brandCampaignState[campaign.campaign_state]}</span></div>
                <h3>{title}</h3><p>{detail}</p>
                {href && <Link href={href}>{destination === "applicants" && ready.applicantLinks ? "Review applications" : "Open campaign"}<span aria-hidden="true"> →</span></Link>}
              </article>;
            })}</div>}
      </section>

      {ready.creators && <section className="role-desk__section" aria-labelledby="brand-creators-heading">
        <div className="role-desk__section-title"><div><p className="role-desk__eyebrow">Published profiles</p><h2 id="brand-creators-heading">Creators to explore</h2></div>
          <Link href={`/brand/creators?${workspaceQuery}`}>See all</Link></div>
        {creatorLoadFailed
          ? <RetryPanel title="Creators could not load." role="brand" workspaceId={workspaceId}/>
          : creators.length === 0
            ? <div className="desk-empty"><h3>No published Creators yet</h3><p>Published Creator profiles will appear here when available.</p></div>
            : <ul className="brand-desk__creators">{creators.map((creator) =>
                <li key={creator.creator_profile_id}>
                  <span className="brand-desk__creator-avatar" aria-hidden="true">
                    {creatorPortraits[creator.creator_profile_id]
                      ? <img src={creatorPortraits[creator.creator_profile_id]} alt=""/>
                      : creator.creator_display_name.slice(0, 1).toUpperCase()}
                  </span>
                  <span className="brand-desk__creator-identity">
                    <strong>{creator.creator_display_name}</strong>
                    <small>{creator.creator_niches.slice(0, 2).join(" · ") || creator.creator_experience || `@${creator.creator_handle}`}</small>
                  </span>
                  <Link href={`/profiles/${encodeURIComponent(creator.creator_handle)}`}>
                    View<span className="visually-hidden"> {creator.creator_display_name}</span>
                  </Link>
                </li>)}</ul>}
      </section>}

      <section className="role-desk__section" aria-labelledby="brand-campaign-list-heading">
        <div className="role-desk__section-title"><div><p className="role-desk__eyebrow">Latest activity</p><h2 id="brand-campaign-list-heading">Campaigns</h2></div></div>
        {campaignLoadFailed ? null : campaigns.length === 0
          ? <div className="desk-empty"><h3>Your workspace is ready</h3><p>Create your first TikTok Shop, UGC, or Meta Ads campaign when campaign management is available.</p></div>
          : <div className="role-desk__cards">{campaigns.slice(0, 5).map((campaign) => {
              const href = ready.campaigns ? `/brand/campaigns?${workspaceQuery}` : null;
              return <article className="brand-desk__campaign" key={campaign.campaign_id}>
                <div className="role-desk__card-heading"><div className={`role-desk__type role-desk__type--${campaign.campaign_type}`}>{brandCampaignKind[campaign.campaign_type]}</div><span>{brandCampaignState[campaign.campaign_state]}</span></div>
                <h3>{campaign.title || campaign.latest_draft_title || "Untitled campaign"}</h3>
                <p>{campaign.pending_review_count} awaiting review · {campaign.applicant_count} applicants</p>
                {href && <Link href={href}>Manage campaign <span aria-hidden="true">→</span></Link>}
              </article>;
            })}</div>}
      </section>
      <section className="role-desk__section"><UnavailablePanel title="Contracts, payouts, and verified analytics are not available yet." detail="Contract sending and payment activity will appear after approved legal terms, signature evidence, and a payment processor are in place."/></section>
      <section className="role-desk__section desk-support-entry" aria-labelledby="brand-support-heading">
        <div><p className="role-desk__eyebrow">Account help</p><h2 id="brand-support-heading">Need a hand?</h2></div>
        <p>Join Cosign on Discord for support. Do not post passwords, payment details, private messages, or confidential campaign information in public channels.</p>
        <div className="desk-support-entry__actions">
          <DiscordSupportAction/>
          {ready.support && <>
            <Link href="/app/support">Private support ticket</Link>
            <Link href="/app/support?mode=bug">Report a bug</Link>
          </>}
        </div>
      </section>
    </main>
    <DeskNavigation role="brand" current="Desk" workspaceId={workspaceId}
      ready={{ Desk: true, Campaigns: ready.campaigns, Creators: ready.creators,
        Contracts: ready.contracts, Inbox: ready.inbox }}/>
  </div>;
}
