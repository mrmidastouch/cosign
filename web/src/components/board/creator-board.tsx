"use client";

import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import Link from "next/link";
import { createAnonymousSupabaseClient } from "@/lib/supabase/public-profiles";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";
import {
  getCreatorApplicationStatuses,
  type ApplicationState,
  type CreatorCampaignApplicationStatus,
} from "@/lib/supabase/applications";
import {
  getPublicCampaignCardMedia,
  listPublicCampaignCards,
  type PublicCampaignCard,
  type PublicCampaignCardMedia,
  type PublicCampaignCursor,
  type PublicCampaignQuery,
} from "@/lib/supabase/public-campaign-cards";
import type { CampaignType } from "@/lib/supabase/campaigns";
import { applicationsOpen, campaignIntakeLabel, futureApplicationDeadline } from "@/lib/campaign-intake";
import { creatorAcceptedApplicationAction } from "@/lib/creator-accepted-application-action";
import {
  CreatorBoardApplicationStatusReads,
  creatorBoardPendingStatus,
  creatorBoardStatusOwnerMatches,
} from "@/lib/creator-board-application-status-reads";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { withBoardReadTimeout } from "@/lib/creator-board-read-timeout";
import { formatMinorCurrency } from "@/lib/money-format.mjs";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import styles from "./creator-board.module.css";

type CardWithMedia = PublicCampaignCard & PublicCampaignCardMedia & {
  creatorApplicationState: ApplicationState | null;
  applicationStatusConfirmed: boolean;
};
export type BoardPage = { cards: PublicCampaignCard[]; nextCursor: PublicCampaignCursor | null };
export type CreatorBoardServices = {
  list: (query: PublicCampaignQuery) => Promise<BoardPage>;
  media: (card: PublicCampaignCard) => Promise<PublicCampaignCardMedia>;
  statuses: (cards: PublicCampaignCard[], ownerUserId: string) => Promise<CreatorCampaignApplicationStatus[]>;
};

const categories: { label: string; kind?: CampaignType }[] = [
  { label: "All" },
  { label: "TikTok Shop", kind: "tiktok_shop" },
  { label: "UGC", kind: "ugc" },
  { label: "Meta Ads", kind: "meta_ads" },
];

const categoryLabel: Record<CampaignType, string> = {
  tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads",
};

const emptyMedia: PublicCampaignCardMedia = { brandAvatarUrl: null, shopImageUrl: null };

const applicationStatusLabels: Record<ApplicationState, string> = {
  submitted: "Application sent",
  under_review: "In review",
  accepted: "Accepted",
  passed: "Not selected",
  withdrawn_by_creator: "Withdrawn",
  campaign_closed: "Campaign closed",
};

function pendingCard(card: PublicCampaignCard): CardWithMedia {
  return { ...card, ...emptyMedia, creatorApplicationState: null, applicationStatusConfirmed: false };
}

function money(minor: number | null, currency: string | null): string | null {
  return formatMinorCurrency(minor, currency);
}

function payTerms(card: PublicCampaignCard): { label: string; value: string }[] {
  const flat = money(card.flat_pay_minor, card.currency_code);
  return [
    flat ? { label: "Flat fee", value: flat } : null,
    card.commission_terms?.trim() ? { label: "Commission", value: card.commission_terms.trim() } : null,
    card.product_terms?.trim() ? { label: "Product", value: card.product_terms.trim() } : null,
    card.reimbursement_terms?.trim() ? { label: "Reimbursement", value: card.reimbursement_terms.trim() } : null,
  ].filter((term): term is { label: string; value: string } => term !== null);
}

function CampaignCard({ card, dealsReady, checkApplicationStatus, statusError, campaignBasePath = "/board/campaigns" }: {
  card: CardWithMedia; dealsReady: boolean; checkApplicationStatus: boolean; statusError: boolean; campaignBasePath?: string;
}) {
  const deadline = futureApplicationDeadline(card.applications_close_at);
  const hasApplication = card.applicationStatusConfirmed && card.creatorApplicationState !== null;
  const terms = payTerms(card);
  const campaignHref = `${campaignBasePath}/${encodeURIComponent(card.campaign_id)}?version=${card.published_version}`;
  const applicationAction = hasApplication
    ? card.creatorApplicationState === "accepted" && dealsReady
      ? creatorAcceptedApplicationAction
      : { href: campaignHref, label: "View application" }
    : { href: campaignHref, label: "View brief" };
  const pendingStatus = creatorBoardPendingStatus(checkApplicationStatus, card.applicationStatusConfirmed, statusError);
  const awaitingApplicationStatus = pendingStatus !== null;
  const openForApplications = !awaitingApplicationStatus && !hasApplication
    && applicationsOpen(card.application_intake, card.applications_close_at);
  return <article className={`creator-board__card ${styles.campaign} ${card.shopImageUrl ? styles.hasProduct : ""}`}>
    <header className={`creator-board__brand-row ${styles.campaignHeader}`}>
      <Link className="creator-board__brand" href={`/profiles/${encodeURIComponent(card.brand_handle)}`}>
        <span className="creator-board__brand-avatar" aria-hidden="true">
          {card.brandAvatarUrl
            ? <img src={card.brandAvatarUrl} alt="" />
            : card.brand_display_name.slice(0, 1).toUpperCase()}
        </span>
        <span className="creator-board__brand-name">{card.brand_display_name}</span>
      </Link>
      <span className={`creator-board__type creator-board__type--${card.campaign_type}`}>
        {categoryLabel[card.campaign_type]}
      </span>
    </header>
    <div className={styles.campaignBody}>
      <div className={styles.brief}>
        <div className={styles.briefHeading}>
          <h2><Link className="creator-board__campaign-link"
            href={campaignHref}>
            {card.title || "Campaign"}
          </Link></h2>
        </div>
        {card.deliverables_summary && <p className="creator-board__summary">{card.deliverables_summary}</p>}
      </div>
      {card.shopImageUrl && <figure className={styles.productFrame}>
        <img className="creator-board__product" src={card.shopImageUrl}
          alt={`Product image for ${card.title || "campaign"}`} loading="lazy" decoding="async" />
      </figure>}
    </div>
    <div className={styles.campaignDetails}>
      <div className={styles.compensation}>
        <span className={styles.detailLabel}>Compensation</span>
        {terms.length > 0
          ? <ul className={styles.termsList}>
              {terms.map((term) => <li key={term.label}>
                <span>{term.label}</span><strong>{term.value}</strong>
              </li>)}
            </ul>
          : <p className="creator-board__pay">See the brief for compensation details</p>}
      </div>
      <div className={`creator-board__card-footer ${styles.timing}`}>
        <div className={styles.timingStatus}>
          <span className={`${styles.intakeStatus} ${openForApplications ? styles.isOpen : ""}`}>{pendingStatus
            ? pendingStatus
            : card.applicationStatusConfirmed && card.creatorApplicationState
            ? applicationStatusLabels[card.creatorApplicationState]
            : campaignIntakeLabel(card.application_intake, card.applications_close_at)}</span>
          {deadline && !awaitingApplicationStatus && !hasApplication && <span className={styles.deadline}>Apply by {deadline.toLocaleDateString()}</span>}
        </div>
        <Link className={styles.nextStep} href={applicationAction.href}>{applicationAction.label}<span aria-hidden="true">→</span></Link>
      </div>
    </div>
  </article>;
}

export function ConnectedCreatorBoard({ appearance = "system", deskReady = false, dealsReady = false,
  communityReady = false, browseOnly = false, publicBrowse = false, ownerUserId, initialPage }: {
  appearance?: "light" | "dark" | "system";
  deskReady?: boolean;
  dealsReady?: boolean;
  communityReady?: boolean;
  browseOnly?: boolean;
  publicBrowse?: boolean;
  ownerUserId?: string;
  initialPage?: BoardPage | null;
}) {
  const services = useMemo<CreatorBoardServices>(() => {
    // An anonymous client keeps owner-readable drafts out of public discovery.
    const publicClient = createAnonymousSupabaseClient();
    const creatorClient = createBrowserSupabaseClient();
    return {
      list: (query) => listPublicCampaignCards(publicClient, query),
      media: (card) => getPublicCampaignCardMedia(publicClient, card),
      statuses: (cards, expectedOwnerId) => runWithOwnerAccess(
        creatorClient, expectedOwnerId,
        (ownerClient) => getCreatorApplicationStatuses(ownerClient, cards),
      ),
    };
  }, []);
  return <CreatorBoard services={services} appearance={appearance} deskReady={deskReady} dealsReady={dealsReady}
    communityReady={communityReady} browseOnly={browseOnly} publicBrowse={publicBrowse} ownerUserId={ownerUserId}
    initialPage={initialPage} />;
}

export function CreatorBoard({ services, appearance = "system", deskReady = false, dealsReady = false,
  communityReady = false, browseOnly = false, publicBrowse = false, ownerUserId, initialPage }: {
  services: CreatorBoardServices;
  appearance?: "light" | "dark" | "system";
  deskReady?: boolean;
  dealsReady?: boolean;
  communityReady?: boolean;
  browseOnly?: boolean;
  publicBrowse?: boolean;
  ownerUserId?: string;
  initialPage?: BoardPage | null;
}) {
  const [draftSearch, setDraftSearch] = useState("");
  const [search, setSearch] = useState("");
  const [kind, setKind] = useState<CampaignType | undefined>();
  const [cards, setCards] = useState<CardWithMedia[]>(() => initialPage?.cards.map(pendingCard) ?? []);
  const [cursor, setCursor] = useState<PublicCampaignCursor | null>(initialPage?.nextCursor ?? null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error">(
    initialPage ? "ready" : "loading",
  );
  const [retry, setRetry] = useState(0);
  const [creatorUserId, setCreatorUserId] = useState<string | null>(ownerUserId?.toLowerCase() ?? null);
  const [applicationStatusError, setApplicationStatusError] = useState(false);
  const generation = useRef(0);
  const pageInFlight = useRef(false);
  const statusReads = useRef(new CreatorBoardApplicationStatusReads());
  // Strict Mode replays mount effects in development; share only in-flight
  // public page reads across the replay so settled data can still refresh.
  const pendingPageReads = useRef(new Map<string, Promise<BoardPage>>());
  const initialPageAvailable = useRef(Boolean(initialPage));
  const cardsRef = useRef<CardWithMedia[]>(cards);
  const searchInput = useRef<HTMLInputElement>(null);
  const notificationClient = useMemo(() => createBrowserSupabaseClient(), []);
  const ownerMatches = creatorBoardStatusOwnerMatches(ownerUserId, creatorUserId);

  cardsRef.current = cards;

  useEffect(() => {
    let active = true;
    // The server already verified this page owner. Seeding from that value
    // avoids a redundant Board reload when the initial browser auth read
    // confirms the same account.
    let currentUserId: string | null = ownerUserId?.toLowerCase() ?? null;
    const applyUser = (nextUserId: string | null) => {
      if (!active) return;
      const normalized = nextUserId?.toLowerCase() ?? null;
      if (normalized === currentUserId) return;
      currentUserId = normalized;
      statusReads.current.invalidate();
      setCards((previous) => previous.map((card) => ({
        ...card, creatorApplicationState: null, applicationStatusConfirmed: false,
      })));
      setApplicationStatusError(false);
      setCreatorUserId(normalized);
      if (!publicBrowse) setRetry((value) => value + 1);
    };
    const { data: { subscription } } = notificationClient.auth.onAuthStateChange(
      (event, session) => {
        if (event !== "INITIAL_SESSION") applyUser(session?.user.id ?? null);
      },
    );
    void notificationClient.auth.getUser().then(({ data, error }) => {
      if (active) applyUser(error ? null : data.user?.id ?? null);
    }, () => {
      if (active) applyUser(null);
    });
    return () => {
      active = false;
      subscription.unsubscribe();
    };
  }, [notificationClient, publicBrowse]);

  const refreshApplicationStatuses = useRef<() => void>(() => {});
  refreshApplicationStatuses.current = () => {
    const snapshot = cardsRef.current;
    if (browseOnly || publicBrowse || !ownerMatches || !ownerUserId || snapshot.length === 0) return;
    const current = generation.current;
    const requested = snapshot.map((card) => ({
      campaign_id: card.campaign_id, published_version: card.published_version,
    }));
    const refresh = statusReads.current.begin(requested);
    void withBoardReadTimeout(services.statuses(snapshot, ownerUserId)).then((statuses) => {
      if (current !== generation.current) return;
      const byCampaign = new Map(statuses.map((status) => [
        `${status.campaign_id}:${status.campaign_version}`, status.application_state,
      ]));
      const requestedKeys = new Set(requested.map((campaign) =>
        `${campaign.campaign_id}:${campaign.published_version}`));
      setCards((previous) => previous.map((card) => {
        const key = `${card.campaign_id}:${card.published_version}`;
        return requestedKeys.has(key) && statusReads.current.isLatest(refresh, {
          campaign_id: card.campaign_id, published_version: card.published_version,
        }) ? {
          ...card,
          creatorApplicationState: byCampaign.get(key) ?? null,
          applicationStatusConfirmed: true,
        } : card;
      }));
      setApplicationStatusError(false);
    }, () => {
      if (current === generation.current
          && requested.some((campaign) => statusReads.current.isLatest(refresh, campaign))) {
        setApplicationStatusError(true);
      }
    });
  };

  useEffect(() => {
    if (browseOnly || publicBrowse || !ownerMatches || !creatorUserId) return;
    let active = true;
    let timer: number | null = null;
    const run = () => {
      timer = null;
      if (active && document.visibilityState === "visible") {
        refreshApplicationStatuses.current();
      }
    };
    const schedule = () => {
      if (!active || document.visibilityState !== "visible" || timer !== null) return;
      timer = window.setTimeout(run, 140);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") schedule();
    };
    const unsubscribe = subscribeToMyNotificationChanges(
      notificationClient, creatorUserId, schedule, schedule,
    );
    window.addEventListener("focus", schedule);
    window.addEventListener("pageshow", schedule);
    window.addEventListener("online", schedule);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      if (timer !== null) window.clearTimeout(timer);
      unsubscribe();
      window.removeEventListener("focus", schedule);
      window.removeEventListener("pageshow", schedule);
      window.removeEventListener("online", schedule);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [browseOnly, creatorUserId, notificationClient, ownerUserId, ownerMatches, publicBrowse]);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    pageInFlight.current = false;
    const query = { kind, search, limit: 20 };
    const queryKey = JSON.stringify(query);
    let pageRequest: Promise<BoardPage> | undefined = initialPage
      && initialPageAvailable.current && retry === 0 && !kind && !search
      ? Promise.resolve(initialPage)
      : pendingPageReads.current.get(queryKey);
    if (!pageRequest) {
      pageRequest = withBoardReadTimeout(Promise.resolve().then(() => services.list(query)));
      pendingPageReads.current.set(queryKey, pageRequest);
      void pageRequest.then(() => {
        if (pendingPageReads.current.get(queryKey) === pageRequest) {
          pendingPageReads.current.delete(queryKey);
        }
      }, () => {
        if (pendingPageReads.current.get(queryKey) === pageRequest) {
          pendingPageReads.current.delete(queryKey);
        }
      });
    }
    pageRequest.then(async (page) => {
      if (!active || current !== generation.current) return;
      setCards(page.cards.map(pendingCard));
      setCursor(page.nextCursor);
      setState("ready");
      const canReadStatuses = !browseOnly && !publicBrowse && ownerMatches && typeof ownerUserId === "string";
      const statusRequest = canReadStatuses ? statusReads.current.begin(page.cards.map((card) => ({
        campaign_id: card.campaign_id, published_version: card.published_version,
      }))) : null;
      // Resolve status independently so slow campaign media cannot hold it up.
      void Promise.all(page.cards.map((card) => withBoardReadTimeout(services.media(card)).catch(() => emptyMedia)))
        .then((media) => {
          if (!(active && current === generation.current)) return;
          setCards((previous) => previous.map((card) => {
            const index = page.cards.findIndex((loaded) => loaded.campaign_id === card.campaign_id
              && loaded.published_version === card.published_version);
            return index < 0 ? card : { ...card, ...media[index] };
          }));
        });
      if (canReadStatuses && statusRequest !== null) {
        void withBoardReadTimeout(services.statuses(page.cards, ownerUserId)).catch(() => null).then((statuses) => {
          if (!(active && current === generation.current)) return;
          if (statuses === null && statusRequest !== null && page.cards.some((card) =>
            statusReads.current.isLatest(statusRequest, {campaign_id: card.campaign_id, published_version: card.published_version}))) {
            setApplicationStatusError(true);
          }
          const statusByCampaign = new Map((statuses ?? []).map((status) => [
            `${status.campaign_id}:${status.campaign_version}`, status.application_state,
          ]));
          setCards((previous) => previous.map((card) => {
            const index = page.cards.findIndex((loaded) => loaded.campaign_id === card.campaign_id
              && loaded.published_version === card.published_version);
            if (index < 0) return card;
            const key = `${card.campaign_id}:${card.published_version}`;
            return statuses && statusRequest !== null && statusReads.current.isLatest(statusRequest, {
              campaign_id: card.campaign_id, published_version: card.published_version,
            }) ? {
              ...card,
              creatorApplicationState: statusByCampaign.get(key) ?? null,
              applicationStatusConfirmed: true,
            } : card;
          }));
        });
      }
    }, () => {
      if (active && current === generation.current) setState("error");
    });
    return () => { active = false; };
  }, [services, kind, search, retry, browseOnly, ownerUserId, publicBrowse, initialPage]);

  async function loadMore() {
    if (!cursor || state === "more" || pageInFlight.current) return;
    pageInFlight.current = true;
    const current = generation.current;
    setState("more");
    try {
      const page = await withBoardReadTimeout(services.list({ kind, search, before: cursor, limit: 20 }));
      if (current !== generation.current) return;
      const next = page.cards.map(pendingCard);
      setCards((previous) => [...previous, ...next]);
      setCursor(page.nextCursor);
      setState("ready");
      const canReadStatuses = !browseOnly && !publicBrowse && ownerMatches && typeof ownerUserId === "string";
      const statusRequest = canReadStatuses ? statusReads.current.begin(page.cards.map((card) => ({
        campaign_id: card.campaign_id, published_version: card.published_version,
      }))) : null;
      // Resolve status independently so slow campaign media cannot hold it up.
      void Promise.all(page.cards.map((card) => withBoardReadTimeout(services.media(card)).catch(() => emptyMedia)))
        .then((media) => {
          if (!(current === generation.current)) return;
          setCards((previous) => previous.map((card) => {
            const index = page.cards.findIndex((newCard) => newCard.campaign_id === card.campaign_id
              && newCard.published_version === card.published_version);
            return index < 0 ? card : { ...card, ...media[index] };
          }));
        });
      if (canReadStatuses && statusRequest !== null) {
        void withBoardReadTimeout(services.statuses(page.cards, ownerUserId)).catch(() => null).then((statuses) => {
          if (!(current === generation.current)) return;
          if (statuses === null && statusRequest !== null && page.cards.some((card) =>
            statusReads.current.isLatest(statusRequest, {campaign_id: card.campaign_id, published_version: card.published_version}))) {
            setApplicationStatusError(true);
          }
          const statusByCampaign = new Map((statuses ?? []).map((status) => [
            `${status.campaign_id}:${status.campaign_version}`, status.application_state,
          ]));
          setCards((previous) => previous.map((card) => {
            const index = page.cards.findIndex((newCard) => newCard.campaign_id === card.campaign_id
              && newCard.published_version === card.published_version);
            if (index < 0) return card;
            const key = `${card.campaign_id}:${card.published_version}`;
            return statuses && statusRequest !== null && statusReads.current.isLatest(statusRequest, {
              campaign_id: card.campaign_id, published_version: card.published_version,
            }) ? {
              ...card,
              creatorApplicationState: statusByCampaign.get(key) ?? null,
              applicationStatusConfirmed: true,
            } : card;
          }));
        });
      }
    } catch {
      if (current === generation.current) setState("more_error");
    } finally {
      if (current === generation.current) pageInFlight.current = false;
    }
  }

  function applyQuery(nextKind: CampaignType | undefined, nextSearch: string, nextDraftSearch = nextSearch) {
    generation.current++;
    initialPageAvailable.current = false;
    setDraftSearch(nextDraftSearch);
    setSearch(nextSearch);
    setKind(nextKind);
    setCards([]);
    setCursor(null);
    setApplicationStatusError(false);
    setState("loading");
  }

  function submitSearch(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const normalized = draftSearch.trim();
    if (normalized.length > 80) return;
    applyQuery(kind, normalized);
    if (normalized === search) setRetry((value) => value + 1);
  }

  function clearFilters() {
    applyQuery(undefined, "");
    searchInput.current?.focus();
  }

  function clearSearch() {
    applyQuery(kind, "");
    searchInput.current?.focus();
  }

  function clearCampaignType() {
    const normalized = draftSearch.trim();
    applyQuery(undefined, normalized, normalized);
    searchInput.current?.focus();
  }

  const loading = state === "loading" || state === "more";
  const statusMessage = state === "loading" ? "Loading campaigns."
    : state === "more" ? "Loading more campaigns."
      : state === "error" ? ""
      : `${cards.length} ${cards.length === 1 ? "campaign" : "campaigns"} shown.`;

  return <div className={`role-desk role-desk--creator role-desk--${appearance}${publicBrowse ? "" : " creator-desk-view"} creator-board ${styles.board} ${publicBrowse ? styles.publicDirectory : ""}`}
    data-public-directory={publicBrowse ? "true" : undefined}>
    {!publicBrowse && <header className="creator-board__header">
      <img src="/cosign-wordmark-aligned.png" alt="Cosign" />
      <div className={styles.headerActions}>
        <span className="creator-board__header-label">Creator</span>
        <SignOutControl destination="/auth?mode=signin" placement="inline" />
      </div>
    </header>}
    <main id={publicBrowse ? "main-content" : undefined} tabIndex={publicBrowse ? -1 : undefined}
      className="creator-board__main">
      {publicBrowse ? <div className={styles.publicBrowseHero}>
        <WorkspacePageHeading className={styles.intro} title="Campaigns"
          description="Review the brief, scope, and compensation before applying." />
      </div> : <WorkspacePageHeading className={styles.intro} title="Campaigns"
        description="Review the brief, scope, and compensation before applying."/>}
      {browseOnly && !publicBrowse && <p className={styles.setupNotice} role="note">
        Your profile is incomplete. <a href="/onboarding?role=creator">Continue setup</a>
      </p>}
      <div className={styles.controls}>
        <div className={styles.searchBlock}>
          <label className={styles.controlLabel} htmlFor="board-search">Search campaigns</label>
          <form className="creator-board__search" onSubmit={submitSearch} role="search" aria-label="Search published campaigns">
            <input ref={searchInput} id="board-search" type="search" maxLength={80} value={draftSearch}
              onChange={(event) => setDraftSearch(event.target.value)} placeholder="Title or brand" />
            <button type="submit">Search</button>
          </form>
        </div>
        <div className={styles.filterBlock}>
          <p className={styles.controlLabel}>Campaign type</p>
          <div className="creator-board__filters" role="group" aria-label="Campaign category">
            {categories.map((category) => <button key={category.label} type="button"
              className={kind === category.kind ? "is-selected" : ""}
              aria-pressed={kind === category.kind}
              onClick={() => {
                if (kind === category.kind) return;
                const normalized = draftSearch.trim();
                applyQuery(category.kind, normalized, normalized);
              }}>{category.label}</button>)}
          </div>
        </div>
      </div>
      <p className={styles.visuallyHidden} role="status" aria-live="polite">{statusMessage}</p>
      <section id="board-results" className="creator-board__results" aria-labelledby="board-results-title" aria-busy={loading}>
        <div className={styles.resultsHeading}>
          <h2 id="board-results-title">Published briefs</h2>
          {cards.length > 0 && <span className={styles.resultCount}>{cards.length} shown</span>}
        </div>
        {state === "loading" && <p className="creator-board__message">Loading campaigns…</p>}
        {state === "error" && <div className="creator-board__message" role="alert">
          <p>Campaigns could not load. Check your connection and try again.</p>
          <button type="button" onClick={() => { setState("loading"); setRetry((value) => value + 1); }}>Try again</button>
        </div>}
        {applicationStatusError && <p className={styles.statusRefreshError} role="alert">
          Your application status could not refresh. Any confirmed statuses remain visible.
          <button type="button" onClick={() => refreshApplicationStatuses.current()}>
            Retry status update
          </button>
        </p>}
        {state !== "loading" && state !== "error" && cards.length === 0 && <div className="creator-board__message">
          <p>{search && kind
            ? <>No published campaigns match “{search}” in {categoryLabel[kind]}.</>
            : search ? <>No published campaigns match “{search}”.</>
              : kind ? <>No published {categoryLabel[kind]} campaigns yet.</>
                : "No published campaigns yet."}</p>
          {(search || kind) && <div className={styles.emptyActions}>
            {search && kind
              ? <button type="button" onClick={clearFilters}>Clear filters</button>
              : search
                ? <button type="button" onClick={clearSearch}>Clear search</button>
                : <button type="button" onClick={clearCampaignType}>Show all types</button>}
          </div>}
        </div>}
        {cards.map((card) => <CampaignCard key={card.campaign_id} card={card} dealsReady={dealsReady}
          checkApplicationStatus={!browseOnly && !publicBrowse && Boolean(ownerUserId)} statusError={applicationStatusError}
          campaignBasePath={publicBrowse ? "/campaigns" : "/board/campaigns"} />)}
        {state === "more_error" && <p className={styles.moreError} role="alert">Couldn’t load more campaigns.</p>}
        {cursor && <button className="creator-board__more" type="button"
          disabled={state === "more"} onClick={loadMore}>
          {state === "more" ? "Loading more…" : state === "more_error" ? "Try again" : "Load more campaigns"}
        </button>}
      </section>
    </main>
    {!publicBrowse && <DeskNavigation role="creator" current="Board" showIdentity
      ready={{ Desk: deskReady, Board: true, Deals: browseOnly ? false : dealsReady,
        Community: browseOnly ? false : communityReady, Office: !browseOnly, Training: !browseOnly }}/>}
  </div>;
}
