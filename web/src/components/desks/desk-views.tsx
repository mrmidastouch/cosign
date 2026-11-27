import Link from "next/link";
import type { BrandCampaignSummary } from "@/lib/supabase/brand-campaign-summaries";
import { brandCampaignEditorMode } from "@/lib/brand-campaign-editor-access";
import type { DiscoverableCreator } from "@/lib/supabase/brand-creator-discovery";
import type { CreatorDealCard } from "@/lib/supabase/creator-deals";
import type { PublicCampaignCard } from "@/lib/supabase/public-campaign-cards";
import type { CreatorDraft } from "@/lib/supabase/onboarding-drafts";
import type { BrandDraft } from "@/lib/supabase/onboarding-drafts";
import { brandDeskPendingReviews, creatorDeskNextStep, deskRetryTarget } from "@/lib/desks/desk-model";
import { presentDealPaymentStage } from "@/lib/payments/deal-stage";
import { CreatorDeskTitle } from "./creator-desk-title";
import { DeskLiveRefresh } from "./desk-live-refresh";
import { DeskNavigation } from "./desk-navigation";
import { RoleWorkspaceHeader } from "./role-workspace-header";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { formatMinorCurrency } from "@/lib/money-format.mjs";
import brandDeskStyles from "./brand-desk.module.css";
import brandSetupStyles from "./brand-desk-setup.module.css";
import creatorDeskStyles from "./creator-desk-home.module.css";

const creatorSetupSteps: Record<CreatorDraft["current_screen"], { number: number; label: string }> = {
  "CON-ONB-001": { number: 1, label: "Featured accounts" },
  "CON-ONB-002": { number: 2, label: "Experience" },
  "CON-ONB-003": { number: 3, label: "Campaign interests" },
  "CON-ONB-004": { number: 4, label: "Work samples" },
  "CON-ONB-005": { number: 5, label: "Review profile" },
};

const brandSetupSteps: Record<BrandDraft["current_screen"], { number: number; label: string }> = {
  "BR-ONB-001": { number: 1, label: "Business details" },
  "BR-ONB-002": { number: 2, label: "Campaign preferences" },
  "BR-ONB-003": { number: 3, label: "Review profile" },
};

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
  payment_due: presentDealPaymentStage("payment_due").label,
  payment_in_progress: presentDealPaymentStage("payment_in_progress").label,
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

function DiscordSupportAction() {
  return <a href="https://discord.gg/GXcPAjk84h" target="_blank" rel="noopener noreferrer">
    Join Cosign on Discord <span aria-hidden="true">↗</span>
  </a>;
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

/** A private, read-only entry point for a signed-in Creator whose setup is still in progress. */
export function CreatorDeskSetupView({ appearance, name, handle, currentScreen, verifiedAccountStatus,
  browseCampaignsReady }: {
  appearance: "light" | "dark" | "system";
  name: string;
  handle: string;
  currentScreen: CreatorDraft["current_screen"];
  verifiedAccountStatus: "verified" | "required" | "unavailable";
  browseCampaignsReady: boolean;
}) {
  const step = creatorSetupSteps[currentScreen];
  return <div className={`role-desk role-desk--creator role-desk--${appearance} ${creatorDeskStyles.setupRoot}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">Creator</span>
    </header>
    <main className={`role-desk__main ${creatorDeskStyles.setupMain}`} aria-labelledby="creator-setup-desk-title">
      <div className={creatorDeskStyles.setupIntro}>
        <p className="role-desk__eyebrow">Creator workspace</p>
        <h1 id="creator-setup-desk-title">Your Creator profile is in progress.</h1>
        <p>You’re signed in as <strong>{name || "Creator"}</strong> (@{handle}). Continue setup from the step you reached.</p>
      </div>
      <section className={creatorDeskStyles.setupCard} aria-labelledby="creator-setup-step-title">
        <div className={creatorDeskStyles.setupMeta}>
          <span>Profile setup</span>
          <span>Step {step.number} of 5</span>
        </div>
        <h2 id="creator-setup-step-title">{step.label}</h2>
        <div className={creatorDeskStyles.setupTrack} role="progressbar" aria-label="Creator profile setup"
          aria-valuemin={1} aria-valuemax={5} aria-valuenow={step.number}
          aria-valuetext={`Step ${step.number} of 5: ${step.label}`}>
          <span style={{ width: `${step.number * 20}%` }}/>
        </div>
        <p>{currentScreen === "CON-ONB-005"
          ? verifiedAccountStatus === "required"
            ? "A provider-verified social account is required to finish setup."
            : verifiedAccountStatus === "unavailable"
              ? "We couldn’t confirm a provider-verified social account. Continue setup to check its status."
              : "Finish reviewing your profile to unlock Creator workspace tools."
          : "Finish the remaining profile steps. Creator workspace tools stay locked until setup is complete."}</p>
        <div className={creatorDeskStyles.setupActions}>
          <Link className={creatorDeskStyles.setupAction} href="/onboarding?role=creator">
            Continue setup <span aria-hidden="true">→</span>
          </Link>
          {browseCampaignsReady && <Link className={creatorDeskStyles.setupBrowseAction} href="/board">
            Browse campaigns <span aria-hidden="true">↗</span>
          </Link>}
        </div>
      </section>
      <p className={creatorDeskStyles.setupFootnote}>{browseCampaignsReady
        ? "You can browse published briefs now. Applying unlocks after setup and account verification."
        : "You can leave and return to this step later."}</p>
    </main>
  </div>;
}

/** A private, read-only entry point for a signed-in Brand workspace whose setup is incomplete. */
export function BrandDeskSetupView({ appearance, name, handle, workspaceId, currentScreen, workEmailVerified }: {
  appearance: "light" | "dark" | "system";
  name: string;
  handle: string;
  workspaceId: string;
  currentScreen: BrandDraft["current_screen"];
  workEmailVerified: boolean | null;
}) {
  const step = brandSetupSteps[currentScreen];
  const resumeHref = `/onboarding?role=brand&workspace=${encodeURIComponent(workspaceId)}`;
  const setupDetail = currentScreen === "BR-ONB-003"
    ? workEmailVerified === true
      ? "Your work email is verified. Finish profile setup to unlock Brand campaign tools."
      : workEmailVerified === false
        ? "Verify the work email for this workspace to finish setup."
        : "We couldn’t confirm work-email verification. Continue setup to check its status."
    : workEmailVerified === false
      ? "Finish the profile and verify its work email to unlock Brand campaign tools."
      : workEmailVerified === null
        ? "Finish the profile to unlock Brand campaign tools. Work-email verification could not be checked."
        : "Finish the remaining profile steps to unlock Brand campaign tools.";
  return <div className={`role-desk role-desk--brand role-desk--${appearance} ${brandSetupStyles.root}`}>
    <header className="role-desk__header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span className="role-desk__role">{name}</span>
      <SignOutControl destination="/auth?mode=signin" placement="inline" />
    </header>
    <main className={`role-desk__main ${brandSetupStyles.main}`} aria-labelledby="brand-setup-desk-title">
      <div className={brandSetupStyles.intro}>
        <p className="role-desk__eyebrow">Brand workspace</p>
        <h1 id="brand-setup-desk-title">Your Brand profile is in progress.</h1>
        <p>You’re signed in as <strong>{name || "Brand"}</strong> (@{handle}). Continue setup from the step you reached.</p>
      </div>
      <section className={brandSetupStyles.card} aria-labelledby="brand-setup-step-title">
        <div className={brandSetupStyles.meta}>
          <span>Profile setup</span>
          <span>Step {step.number} of 3</span>
        </div>
        <h2 id="brand-setup-step-title">{step.label}</h2>
        <div className={brandSetupStyles.track} role="progressbar" aria-label="Brand profile setup"
          aria-valuemin={1} aria-valuemax={3} aria-valuenow={step.number}
          aria-valuetext={`Step ${step.number} of 3: ${step.label}`}>
          <span style={{ width: `${(step.number / 3) * 100}%` }}/>
        </div>
        <p>{setupDetail}</p>
        <Link className={brandSetupStyles.action} href={resumeHref}>
          Continue setup <span aria-hidden="true">→</span>
        </Link>
      </section>
      <p className={brandSetupStyles.footnote}>Campaign tools remain unavailable until setup is complete.</p>
    </main>
  </div>;
}

export function CreatorDeskView({ userId, name, deals, campaigns, unreadCount,
  dealLoadFailed, campaignLoadFailed, profileLoadFailed, notificationLoadFailed,
  ready, avatarUrl = null, appearance }: {
  userId: string;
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
  const profileReviewFallback = !ready.board && deals.length === 0 && !dealLoadFailed;
  const nextHref = next.href ?? (profileReviewFallback ? "/app/creator/profile/edit" : null);
  const showNextAction = nextHref !== null && !(nextHref === "/board" && currentDeals.length === 0);
  const nextActionLabel = nextHref === "/board"
    ? "Browse campaigns"
    : nextHref === "/deals"
      ? "View deals"
      : profileReviewFallback ? "Review profile" : "Open deal";
  const nextTitle = profileReviewFallback
    ? "Review your Creator profile"
    : next.title;
  return <DeskLiveRefresh key={userId} userId={userId}><div className={`role-desk role-desk--creator role-desk--${appearance} creator-desk-view ${creatorDeskStyles.creatorRoot}`}>
    <RoleWorkspaceHeader role="creator" name={name}
      profileHref="/app/creator/profile/edit" avatarUrl={avatarUrl}
      notifications={ready.notifications ? {
        href: "/notifications", unreadCount, loadFailed: notificationLoadFailed,
      } : null}/>
    <main className="role-desk__main">
      <div className={`${creatorDeskStyles.welcome} role-desk__page-heading`}>
        <CreatorDeskTitle/>
        {profileLoadFailed && <div className="desk-profile-error" role="status">Your profile name could not load. <form action="" method="get"><button type="submit">Retry</button></form></div>}
      </div>

      {showNextAction && <section className={`creator-desk__next ${creatorDeskStyles.nextAction}`} aria-labelledby="creator-next-heading">
        <div className={creatorDeskStyles.nextCopy}>
          <p className={creatorDeskStyles.nextState}>{next.stateLabel}</p>
          <h2 id="creator-next-heading">{nextTitle}</h2>
          <p>{profileReviewFallback
            ? "Campaign browsing isn’t available for this account. Review the profile Brands see."
            : next.detail}</p>
        </div>
        <Link className={creatorDeskStyles.nextLink} href={nextHref} aria-label={`${nextActionLabel}: ${nextTitle}`}>
          <span>{nextActionLabel}</span><span aria-hidden="true">↗</span>
        </Link>
      </section>}

      <section className={`role-desk__section ${creatorDeskStyles.workSection}`} aria-label="Creator work">
        <section className={creatorDeskStyles.workGroup} aria-labelledby="creator-work-heading">
          <div className={creatorDeskStyles.groupHeading}>
            <h2 id="creator-work-heading">Deals</h2>
            {ready.deals && <Link href="/deals">All deals <span aria-hidden="true">→</span></Link>}
          </div>
          {dealLoadFailed ? <RetryPanel title="Deals could not load." role="creator"/> : currentDeals.length === 0
            ? <div className={creatorDeskStyles.emptyState}>
                <h3>No active deals</h3>
                <p>Accepted offers and active work appear here.</p>
              </div>
            : <ul className={creatorDeskStyles.workList}>{currentDeals.slice(0, 3).map((deal) => {
                const href = ready.workspace ? `/deals/${deal.deal_id}` : ready.deals ? "/deals" : null;
                const title = deal.title?.trim() || deal.brand_display_name.trim() || dealKind[deal.campaign_type];
                const detail = deal.title?.trim() ? deal.brand_display_name : dealKind[deal.campaign_type];
                const content = <>
                  <span className={creatorDeskStyles.itemCopy}><strong>{title}</strong><small>{detail}</small></span>
                  <span className={creatorDeskStyles.itemMeta}><small>{dealStage[deal.deal_stage]}</small>{href && <span aria-hidden="true">↗</span>}</span>
                </>;
                return <li key={deal.deal_id}>
                  {href
                    ? <Link className={creatorDeskStyles.workItem} href={href} aria-label={`${title} · ${dealStage[deal.deal_stage]}`}>{content}</Link>
                    : <div className={creatorDeskStyles.workItem}>{content}</div>}
                </li>;
              })}</ul>}
        </section>

        <section className={creatorDeskStyles.workGroup} aria-labelledby="creator-campaigns-heading">
          <div className={creatorDeskStyles.groupHeading}>
            <h2 id="creator-campaigns-heading">Open campaigns</h2>
            {ready.board && <Link href="/board">Browse <span aria-hidden="true">→</span></Link>}
          </div>
          {!ready.board ? <div className={creatorDeskStyles.emptyState}>
                <h3>Campaign browsing is unavailable</h3>
                <p>Campaign browsing is not enabled yet.</p>
              </div>
            : campaignLoadFailed ? <RetryPanel title="Campaign postings could not load." role="creator"/> : campaigns.length === 0
            ? <div className={creatorDeskStyles.emptyState}>
                <h3>No new campaigns to show</h3>
              </div>
            : <ul className={creatorDeskStyles.workList}>{campaigns.slice(0, 3).map((campaign) => {
                const pay = formatCampaignPay(campaign);
                const href = ready.board
                  ? `/board/campaigns/${campaign.campaign_id}?version=${campaign.published_version}`
                  : null;
                const title = campaign.title?.trim() || campaign.brand_display_name;
                const content = <>
                  <span className={creatorDeskStyles.itemCopy}><strong>{title}</strong>
                    <small>{campaign.brand_display_name} · {campaignKind[campaign.campaign_type]}</small></span>
                  <span className={creatorDeskStyles.itemMeta}>{pay && <small>{pay} flat</small>}{href && <span aria-hidden="true">↗</span>}</span>
                </>;
                return <li key={campaign.campaign_id}>
                  {href
                    ? <Link className={creatorDeskStyles.workItem} href={href} aria-label={`View posting: ${title}`}>{content}</Link>
                    : <div className={creatorDeskStyles.workItem}>{content}</div>}
                </li>;
              })}</ul>}
        </section>
      </section>

      <footer className={creatorDeskStyles.support} aria-label="Support links">
        <span>Support</span>
        <DiscordSupportAction/>
        {ready.support && <>
          <Link href="/app/support">Private support</Link>
          <Link href="/app/support?mode=bug">Report a bug</Link>
        </>}
      </footer>
    </main>
    <DeskNavigation role="creator" current="Desk" identityName={name}
      ready={{ Desk: true, Board: ready.board, Deals: ready.deals, Community: ready.community }}/>
  </div></DeskLiveRefresh>;
}

export function BrandDeskView({ userId, brandName, workspaceId, workspaceOwner, campaigns, campaignsHasMore, creators, creatorPortraits,
  unreadCount, campaignLoadFailed, creatorLoadFailed, notificationLoadFailed,
  ready, avatarUrl = null, appearance }: {
  userId: string;
  appearance: "light" | "dark" | "system";
  brandName: string;
  workspaceId: string;
  workspaceOwner: boolean;
  campaigns: BrandCampaignSummary[];
  campaignsHasMore: boolean;
  creators: DiscoverableCreator[];
  creatorPortraits: Record<string, string>;
  unreadCount: number | null;
  campaignLoadFailed: boolean;
  creatorLoadFailed: boolean;
  notificationLoadFailed: boolean;
  avatarUrl?: string | null;
  ready: { campaigns: boolean; creators: boolean; inbox: boolean; contracts: boolean; notifications: boolean; applicantLinks: boolean; support: boolean };
}) {
  const reviewCampaigns = campaigns.filter((campaign) => brandDeskPendingReviews(campaign) > 0 &&
    (workspaceOwner || campaign.review_applications_visible === true));
  const setupCampaigns = campaigns.filter((campaign) =>
    brandDeskPendingReviews(campaign) === 0
      && campaign.campaign_state === "draft"
      && brandCampaignEditorMode(workspaceOwner, campaign.campaign_type, campaign.campaign_state, campaign) !== null);
  const pendingCheckCampaigns = campaigns.filter((campaign) =>
    brandDeskPendingReviews(campaign) === 0 && campaign.campaign_state === "pending_checks");
  const actionCampaigns = [...reviewCampaigns, ...setupCampaigns];
  const activeCampaigns = campaigns.filter((campaign) =>
    campaign.campaign_state === "published" || campaign.campaign_state === "paused");
  const workspaceQuery = `workspace=${encodeURIComponent(workspaceId)}`;
  const campaignsHref = `/brand/campaigns?${workspaceQuery}`;
  const createCampaignHref = `${campaignsHref}#brand-campaign-create-title`;
  return <DeskLiveRefresh key={userId} userId={userId}><div className={`role-desk role-desk--brand role-desk--${appearance} brand-desk-view ${brandDeskStyles.root}`}>
    <RoleWorkspaceHeader role="brand" name={brandName}
      profileHref={`/app/brand/profile/edit?workspace=${encodeURIComponent(workspaceId)}`}
      avatarUrl={avatarUrl}
      notifications={ready.notifications ? {
        href: `/brand/notifications?${workspaceQuery}`, unreadCount,
        loadFailed: notificationLoadFailed,
      } : null}/>
    <main className={`role-desk__main ${brandDeskStyles.main}`}>
      <div className={brandDeskStyles.intro}>
        <div>
          <h1>{brandName}</h1>
          <p>Manage campaigns and review applications.</p>
        </div>
        {ready.campaigns && workspaceOwner && <Link className={brandDeskStyles.createLink} href={createCampaignHref}>
          Create campaign <span aria-hidden="true">→</span>
        </Link>}
      </div>

      {campaignsHasMore && <p className={brandDeskStyles.moreActions}>Showing your most recently updated campaigns. {ready.campaigns && <Link href={campaignsHref}>View all campaigns</Link>}</p>}
      <div className={brandDeskStyles.content}>
      <section className={brandDeskStyles.section} aria-labelledby="brand-review-heading">
        <div className={brandDeskStyles.sectionHeading}><h2 id="brand-review-heading">Needs your attention</h2>
          {ready.campaigns && <Link href={campaignsHref}>All campaigns <span aria-hidden="true">→</span></Link>}</div>
        {campaignLoadFailed ? <RetryPanel title="Campaigns could not load."
          role="brand" workspaceId={workspaceId}/> :
          actionCampaigns.length === 0
            ? <div className={brandDeskStyles.caughtUp} role="status">
                <div><h3>{campaignsHasMore ? "Nothing to review in this view" : campaigns.length === 0 ? "No campaigns yet" : "Nothing to review"}</h3>
                  <p>{campaignsHasMore ? "Older campaigns may have work awaiting review." : campaigns.length === 0
                    ? workspaceOwner ? "Your campaigns will appear here after you publish one." : "Assigned campaigns will appear here."
                    : "New applications and drafts will appear here."}</p></div>
                {ready.campaigns && <Link href={campaigns.length === 0 && !campaignsHasMore && workspaceOwner ? createCampaignHref : campaignsHref}>
                  {campaigns.length === 0 && !campaignsHasMore && workspaceOwner ? "Create a campaign" : "View campaigns"}<span aria-hidden="true">→</span>
                </Link>}
              </div>
            : <ul className={brandDeskStyles.actionList}>
                {actionCampaigns.slice(0, 3).map((campaign) => {
                  const needsReview = brandDeskPendingReviews(campaign) > 0;
                  const href = needsReview
                    ? ready.applicantLinks
                      ? `/brand/campaigns/${campaign.campaign_id}/applicants?${workspaceQuery}`
                      : ready.campaigns ? `/brand/campaigns?${workspaceQuery}` : null
                    : ready.campaigns
                      ? `/brand/campaigns/${campaign.campaign_id}/edit?${workspaceQuery}`
                      : null;
                  const action = needsReview
                    ? ready.applicantLinks ? "Review applications" : "Open campaign list"
                    : "Continue draft";
                  return <li className={brandDeskStyles.actionRow} key={campaign.campaign_id}>
                    <div><h3>{campaign.title || campaign.latest_draft_title || "Untitled campaign"}</h3>
                      <p>{needsReview
                        ? `${brandDeskPendingReviews(campaign)} application${brandDeskPendingReviews(campaign) === 1 ? "" : "s"} to review · ${brandCampaignKind[campaign.campaign_type]}`
                        : `Finish campaign setup · ${brandCampaignKind[campaign.campaign_type]}`}</p></div>
                    {href && <Link href={href}>{action}<span aria-hidden="true">→</span></Link>}
                  </li>;
                })}
                {actionCampaigns.length > 3 && <li className={brandDeskStyles.moreActions}>
                  {actionCampaigns.length - 3} more in this view need attention.
                </li>}
              </ul>}
        {!campaignLoadFailed && pendingCheckCampaigns.length > 0 && <div className={brandDeskStyles.pendingChecks}>
          <div className={brandDeskStyles.pendingChecksHeading}>
            <h3>Campaign checks in progress</h3>
            {ready.campaigns && <Link href={campaignsHref}>View campaigns</Link>}
          </div>
          <ul className={brandDeskStyles.pendingChecksList}>
            {pendingCheckCampaigns.slice(0, 3).map((campaign) => <li key={campaign.campaign_id}>
              <span><strong>{campaign.title || campaign.latest_draft_title || "Untitled campaign"}</strong>
                <small>{brandCampaignKind[campaign.campaign_type]}</small></span>
              <span>{brandCampaignState[campaign.campaign_state]}</span>
            </li>)}
          </ul>
          {pendingCheckCampaigns.length > 3 && <p className={brandDeskStyles.moreActions}>
            {pendingCheckCampaigns.length - 3} more awaiting checks.
          </p>}
        </div>}
      </section>

      {ready.creators && <section className="role-desk__section brand-desk__creator-section" aria-labelledby="brand-creators-heading">
        <div className={brandDeskStyles.sectionHeading}><h2 id="brand-creators-heading">Creators to explore</h2>
          <Link href={`/brand/creators?${workspaceQuery}`}>Browse creators</Link></div>
        {creatorLoadFailed
          ? <RetryPanel title="Creators could not load." role="brand" workspaceId={workspaceId}/>
          : creators.length === 0
            ? <p className={brandDeskStyles.emptyLine}>Published Creator profiles will appear here.</p>
            : <ul className={`brand-desk__creators ${brandDeskStyles.creatorList}`}>{creators.map((creator) =>
                <li key={creator.creator_profile_id}>
                  <span className="brand-desk__creator-avatar" aria-hidden="true">
                    {creatorPortraits[creator.creator_profile_id]
                      ? <img src={creatorPortraits[creator.creator_profile_id]} alt=""/>
                      : creator.creator_display_name.slice(0, 1).toUpperCase()}
                  </span>
                  <span className="brand-desk__creator-identity">
                    <strong>{creator.creator_display_name}</strong>
                    <small>{creator.creator_niches.slice(0, 2).join(" · ") || creator.creator_experience || `@${creator.creator_handle}`}</small>
                    {creator.creator_campaign_types.length > 0 && <small className={brandDeskStyles.creatorCampaignTypes}>
                      {creator.creator_campaign_types.slice(0, 3).map((type) => brandCampaignKind[type]).join(" · ")}
                    </small>}
                  </span>
                  <Link className={brandDeskStyles.creatorProfileLink}
                    href={`/profiles/${encodeURIComponent(creator.creator_handle)}`} aria-label={`View ${creator.creator_display_name}’s profile`}>
                    View profile<span aria-hidden="true">→</span>
                  </Link>
                </li>)}</ul>}
      </section>}

      <section className={brandDeskStyles.section} aria-labelledby="brand-campaign-list-heading">
        <div className={brandDeskStyles.sectionHeading}><h2 id="brand-campaign-list-heading">Campaigns</h2>
          {ready.campaigns && <Link href={campaignsHref}>Manage <span aria-hidden="true">→</span></Link>}</div>
        {campaignLoadFailed ? null : activeCampaigns.length === 0
          ? <p className={brandDeskStyles.emptyLine}>{campaignsHasMore ? "No published campaigns in this view." : "Published campaigns will appear here."}</p>
          : <ul className={brandDeskStyles.activeList}>{activeCampaigns.slice(0, 5).map((campaign) => <li key={campaign.campaign_id}>
              <span className={brandDeskStyles.activeCopy}><strong>{campaign.title || "Untitled campaign"}</strong>
                <small>{brandCampaignKind[campaign.campaign_type]} · {brandCampaignState[campaign.campaign_state]}
                  {(workspaceOwner || campaign.review_applications_visible === true) &&
                    ` · ${campaign.applicant_count} ${campaign.applicant_count === 1 ? "application" : "applications"} on current brief`}</small></span>
              {ready.campaigns && <Link href={`/brand/campaigns/${campaign.campaign_id}?${workspaceQuery}`} aria-label={`Open ${campaign.title || "untitled campaign"}`}>Open<span aria-hidden="true">→</span></Link>}
            </li>)}</ul>}
      </section>
      </div>
      <footer className={brandDeskStyles.helpFooter} aria-label="Support">
        <span>Need help?</span>
        <div>
          <Link href={`/app/brand/referrals?${workspaceQuery}`}>Referral program</Link>
          <DiscordSupportAction/>
          {ready.support && <>
            <Link href="/app/support">Private support ticket</Link>
            <Link href="/app/support?mode=bug">Report a bug</Link>
          </>}
        </div>
      </footer>
    </main>
    <DeskNavigation role="brand" current="Desk" workspaceId={workspaceId} identityName={brandName}
      ready={{ Desk: true, Campaigns: ready.campaigns, Creators: ready.creators,
        Contracts: ready.contracts, Inbox: ready.inbox }}/>
  </div></DeskLiveRefresh>;
}
