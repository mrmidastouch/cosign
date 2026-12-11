"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { brandCampaignEditorMode } from "@/lib/brand-campaign-editor-access";
import { oldestBrandCampaign, refreshBrandCampaignPages } from "@/lib/brand-campaign-page-refresh";
import { CampaignDraftCreateSession } from "@/lib/campaign-draft-save";
import {
  clearBrandCampaignCreateAttempt, getOrCreateBrandCampaignCreateAttempt,
  readPendingBrandCampaignCreate,
} from "@/lib/brand-campaign-create-attempt.mjs";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { createOwnerAccessClient, OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  listBrandCampaignSummaries,
  type BrandCampaignCursor,
  type BrandCampaignPage,
  type BrandCampaignSummary,
} from "@/lib/supabase/brand-campaign-summaries";
import { createCampaignDraft, type CampaignType, type CreateCampaignDraftInput } from "@/lib/supabase/campaigns";
import { formatMinorCurrency } from "@/lib/money-format.mjs";
import { campaignIntakeLabel } from "@/lib/campaign-intake";
import styles from "./brand-campaigns.module.css";

const kinds: { key: CampaignType; label: string }[] = [
  { key: "tiktok_shop", label: "TikTok Shop" },
  { key: "ugc", label: "UGC" },
  { key: "meta_ads", label: "Meta Ads" },
];

function CampaignFormatIcon({ type }: { type: CampaignType }) {
  return <svg className="brand-campaigns__format-icon" viewBox="0 0 24 24" fill="none"
    stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {type === "tiktok_shop" && <>
      <path d="M10 17V5l10-2v12" />
      <path d="M10 9c2.2 2.1 5.3 3.1 10 3.1" />
      <circle cx="7" cy="17" r="3" />
      <circle cx="17" cy="15" r="3" />
    </>}
    {type === "ugc" && <>
      <rect x="3" y="5" width="13" height="14" rx="2" />
      <path d="m16 10 5-3v10l-5-3" />
      <circle cx="9.5" cy="12" r="3" />
    </>}
    {type === "meta_ads" && <>
      <path d="m3 11 18-5v12L3 14v-3Z" />
      <path d="M7 15v3a2 2 0 0 0 2 2h1.5l1.3-4.6" />
      <path d="M3 11v3" />
    </>}
  </svg>;
}

type CampaignStage = "published" | "drafts" | "past";
type StageFilter = "all" | CampaignStage;

const campaignStages: { key: CampaignStage; label: string }[] = [
  { key: "published", label: "Published" },
  { key: "drafts", label: "Drafts & checks" },
  { key: "past", label: "Paused & past" },
];

function campaignCreateStorage(): Storage | undefined {
  try { return window.localStorage; } catch { return undefined; }
}

type CreateCampaignOptions = Pick<CreateCampaignDraftInput, "kind" | "visibility">;
export type BrandCampaignServices = {
  list: (workspaceId: string, before: BrandCampaignCursor | null) => Promise<BrandCampaignPage>;
  create: (workspaceId: string, options: CreateCampaignOptions, requestId: string) => Promise<string>;
};

function money(minor: number | null, currency: string | null): string | null {
  return formatMinorCurrency(minor, currency);
}

function compensation(summary: BrandCampaignSummary): string {
  if (summary.budget_visible !== true) return "Budget details aren’t available for your role";
  const flat = money(summary.flat_pay_minor, summary.currency_code);
  return [flat ? `${flat} flat` : null, summary.commission_terms,
    summary.product_terms, summary.reimbursement_terms]
    .filter((part): part is string => !!part?.trim()).join(" · ") || "Compensation not set";
}

function stateLabel(summary: BrandCampaignSummary): string {
  const labels: Record<BrandCampaignSummary["campaign_state"], string> = {
    draft: "Draft", pending_checks: "Pending checks", published: "Published",
    paused: "Paused", filled_or_closed: "Closed", archived: "Archived",
    removed: "Removed",
  };
  return labels[summary.campaign_state];
}

function campaignStage(summary: BrandCampaignSummary): CampaignStage {
  switch (summary.campaign_state) {
    case "published": return "published";
    case "draft":
    case "pending_checks": return "drafts";
    case "paused":
    case "filled_or_closed":
    case "archived":
    case "removed": return "past";
  }
}

function campaignMatchesSearch(summary: BrandCampaignSummary, query: string): boolean {
  if (!query) return true;
  const fields = [
    summary.title,
    summary.latest_draft_title,
    summary.deliverables_summary,
    kinds.find((kind) => kind.key === summary.campaign_type)?.label,
    stateLabel(summary),
    summary.visibility === "invite_only" ? "Invite-only" : "Public",
    compensation(summary),
  ].filter((field): field is string => !!field?.trim());
  return fields.some((field) => field.toLowerCase().includes(query));
}

export function ConnectedBrandCampaigns({ appearance = "system", workspaceId, userId, brandName, workspaceOwner, inboxReady = false,
  creatorsReady = false, contractsReady = false, deskReady = false, inviteOnlyReady = false, initialStage = "all", initialPage }: {
  workspaceId: string; userId: string; brandName: string; workspaceOwner: boolean; inboxReady?: boolean;
  appearance?: "light" | "dark" | "system";
  creatorsReady?: boolean; contractsReady?: boolean; deskReady?: boolean;
  inviteOnlyReady?: boolean;
  initialStage?: StageFilter;
  initialPage: BrandCampaignPage | null;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [accessLost, setAccessLost] = useState<"account" | "workspace" | null>(null);
  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() !== userId.toLowerCase()) setAccessLost("account");
    });
    return () => subscription.unsubscribe();
  }, [client, userId]);

  const services = useMemo<BrandCampaignServices>(() => ({
    list: async (id, before) => {
      const { data: { session }, error } = await client.auth.getSession();
      if (error) throw error;
      if (session?.user.id.toLowerCase() !== userId.toLowerCase() || !session.access_token) {
        setAccessLost("account");
        throw new OwnerSessionMismatchError();
      }
      try {
        // The route verified the account. Pin the request to that account's
        // token so switching sessions cannot change the identity mid-read.
        return await listBrandCampaignSummaries(createOwnerAccessClient(session.access_token), id, before);
      } catch (cause) {
        if (cause && typeof cause === "object" && "code" in cause && cause.code === "42501") {
          setAccessLost((current) => current ?? "workspace");
        }
        throw cause;
      }
    },
    create: (id, options, requestId) => runWithOwnerAccess(client, userId, (owner) =>
      createCampaignDraft(owner, { workspaceId: id, ...options, requestId })),
  }), [client, userId]);

  if (accessLost) return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-campaigns ${styles.theme}`}>
    <main className="brand-campaigns__main">
      <WorkspacePageHeading className="brand-campaigns__intro" title="Campaigns" />
      <div className="brand-campaigns__message brand-campaigns__message--error" role="alert">
        <p>{accessLost === "account" ? "Your account changed. Reload this page to continue."
          : "This Brand workspace is no longer available."}</p>
        <button type="button" onClick={() => window.location.reload()}>Reload page</button>
      </div>
    </main>
  </div>;

  return <BrandCampaigns appearance={appearance} workspaceId={workspaceId} userId={userId} brandName={brandName}
    workspaceOwner={workspaceOwner} initialPage={initialPage}
    services={services} inboxReady={inboxReady} creatorsReady={creatorsReady}
    contractsReady={contractsReady} deskReady={deskReady} inviteOnlyReady={inviteOnlyReady} initialStage={initialStage} />;
}

export function BrandCampaigns({ appearance = "system", workspaceId, userId, brandName, workspaceOwner, services, inboxReady = false,
  creatorsReady = false, contractsReady = false, deskReady = false, inviteOnlyReady = false, initialStage = "all", initialPage = null }: {
  workspaceId: string;
  userId: string;
  brandName: string;
  workspaceOwner: boolean;
  appearance?: "light" | "dark" | "system";
  services: BrandCampaignServices;
  inboxReady?: boolean;
  creatorsReady?: boolean;
  contractsReady?: boolean;
  deskReady?: boolean;
  inviteOnlyReady?: boolean;
  initialStage?: StageFilter;
  initialPage?: BrandCampaignPage | null;
}) {
  const [campaigns, setCampaigns] = useState<BrandCampaignSummary[]>(initialPage?.campaigns ?? []);
  const [cursor, setCursor] = useState<BrandCampaignCursor | null>(initialPage?.nextCursor ?? null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error" | "refreshing" | "refresh_error">(
    initialPage ? "ready" : "loading",
  );
  const [campaignWorkspaceId, setCampaignWorkspaceId] = useState(workspaceId);
  const [campaignUserId, setCampaignUserId] = useState(userId);
  const [retry, setRetry] = useState(0);
  const [creating, setCreating] = useState<CampaignType | "retry" | null>(null);
  const [createUncertain, setCreateUncertain] = useState(false);
  const [createAttemptReady, setCreateAttemptReady] = useState(false);
  const [pendingCreate, setPendingCreate] = useState<(CreateCampaignOptions & { requestId: string }) | null>(null);
  const [inviteOnly, setInviteOnly] = useState(false);
  const [createError, setCreateError] = useState<string | null>(null);
  const [campaignSearch, setCampaignSearch] = useState("");
  const [stageFilter, setStageFilter] = useState<StageFilter>(initialStage);
  const [kindFilter, setKindFilter] = useState<CampaignType | "all">("all");
  const generation = useRef(0);
  const creationGeneration = useRef(0);
  const workspaceScope = useRef(`${userId}:${workspaceId}`);
  const refreshVisibleData = useRef<() => void>(() => {});
  const pendingCreateRequestId = useRef<string | null>(null);
  const currentWorkspace = campaignWorkspaceId === workspaceId && campaignUserId === userId;
  const visibleLoadedCampaigns = currentWorkspace
    ? campaigns.filter((campaign) => workspaceOwner || campaign.view_campaigns_visible === true)
    : [];
  const visibleCursor = currentWorkspace ? cursor : null;
  const createSession = useMemo(() => new CampaignDraftCreateSession<CreateCampaignOptions>(
    ({ input, requestId }) => services.create(workspaceId, input, requestId),
    () => pendingCreateRequestId.current ?? crypto.randomUUID(),
  ), [services, userId, workspaceId]);

  useEffect(() => {
    const current = ++creationGeneration.current;
    setCreateAttemptReady(false);
    setCreating(null);
    setCreateError(null);
    const attempt = readPendingBrandCampaignCreate(campaignCreateStorage(), userId, workspaceId);
    setInviteOnly(attempt?.visibility === "invite_only");
    pendingCreateRequestId.current = attempt?.requestId ?? null;
    setPendingCreate(attempt);
    setCreateUncertain(attempt !== null);
    setCreateError(attempt
      ? "A previous draft creation needs confirmation. Retry it before starting another campaign."
      : null);
    setCreateAttemptReady(true);
    return () => {
      if (current === creationGeneration.current) creationGeneration.current += 1;
    };
  }, [userId, workspaceId]);

  useEffect(() => {
    setStageFilter(initialStage);
  }, [initialStage, workspaceId]);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    const scope = `${userId}:${workspaceId}`;
    if (workspaceScope.current !== scope) {
      workspaceScope.current = scope;
      setCampaignWorkspaceId(workspaceId);
      setCampaignUserId(userId);
      setCampaigns([]);
      setCursor(null);
      setCampaignSearch("");
      setStageFilter(initialStage);
      setKindFilter("all");
      setState("loading");
    }
    if (initialPage && retry === 0) {
      setCampaigns(initialPage.campaigns);
      setCursor(initialPage.nextCursor);
      setState("ready");
      return;
    }
    services.list(workspaceId, null).then((page) => {
      if (!active || current !== generation.current) return;
      setCampaigns(page.campaigns);
      setCursor(page.nextCursor);
      setState("ready");
    }, () => {
      if (active && current === generation.current) setState("error");
    });
    return () => { active = false; };
  }, [userId, workspaceId, services, retry, initialStage, initialPage]);

  async function loadMore() {
    if (!visibleCursor || !currentWorkspace || state === "more" || state === "refreshing") return;
    const current = generation.current;
    setState("more");
    try {
      const page = await services.list(workspaceId, visibleCursor);
      if (current !== generation.current) return;
      setCampaigns((previous) => {
        const seen = new Set(previous.map((campaign) => campaign.campaign_id));
        return [...previous, ...page.campaigns.filter((campaign) => !seen.has(campaign.campaign_id))];
      });
      setCursor(page.nextCursor);
      setState("ready");
    } catch {
      if (current === generation.current) setState("more_error");
    }
  }

  async function refreshCampaigns() {
    if (!currentWorkspace || state === "loading" || state === "more" || state === "refreshing") return;
    const current = ++generation.current;
    setState("refreshing");
    try {
      const page = await refreshBrandCampaignPages(oldestBrandCampaign(campaigns), async (before) => {
        const result = await services.list(workspaceId, before);
        return { items: result.campaigns, nextCursor: result.nextCursor };
      }, () => current === generation.current);
      if (!page || current !== generation.current) return;
      setCampaigns(page.items);
      setCursor(page.nextCursor);
      setState("ready");
    } catch {
      if (current === generation.current) {
        setState(campaigns.length > 0 ? "refresh_error" : "error");
      }
    }
  }

  refreshVisibleData.current = () => { void refreshCampaigns(); };

  useEffect(() => {
    let active = true;
    let scheduledRefresh: number | null = null;
    const scheduleRefresh = () => {
      if (!active || document.visibilityState !== "visible" || scheduledRefresh !== null) return;
      scheduledRefresh = window.setTimeout(() => {
        scheduledRefresh = null;
        if (active && document.visibilityState === "visible" && document.hasFocus() !== false) {
          refreshVisibleData.current();
        }
      }, 140);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };
    const onPageShow = (event: PageTransitionEvent) => {
      if (event.persisted) scheduleRefresh();
    };
    const fallbackRefresh = window.setInterval(scheduleRefresh, 60_000);
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", onPageShow);
    window.addEventListener("online", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      if (scheduledRefresh !== null) window.clearTimeout(scheduledRefresh);
      window.clearInterval(fallbackRefresh);
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", onPageShow);
      window.removeEventListener("online", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [userId, workspaceId]);

  async function createDraft(kind: CampaignType | null) {
    if (!workspaceOwner || !currentWorkspace || creating || !createAttemptReady) return;
    const currentGeneration = creationGeneration.current;
    const ownerId = userId;
    const targetWorkspaceId = workspaceId;
    let attempt = pendingCreate;
    try {
      if (!attempt && kind) {
        attempt = getOrCreateBrandCampaignCreateAttempt(campaignCreateStorage(), ownerId, targetWorkspaceId, {
          kind, visibility: inviteOnlyReady && inviteOnly ? "invite_only" : "public",
        });
        pendingCreateRequestId.current = attempt.requestId;
        setPendingCreate(attempt);
      }
      if (!attempt || (kind !== null && kind !== attempt.kind)) return;
    } catch (cause) {
      setCreateError(cause instanceof Error ? cause.message : "Couldn’t prepare the campaign draft request.");
      return;
    }
    const pendingAttempt = attempt;
    setCreating(kind ? pendingAttempt.kind : "retry");
    setCreateError(null);
    try {
      const id = createSession.hasPendingResult
        ? await createSession.retryPending()
        : await createSession.create({ kind: pendingAttempt.kind, visibility: pendingAttempt.visibility });
      clearBrandCampaignCreateAttempt(campaignCreateStorage(), ownerId, targetWorkspaceId, pendingAttempt.requestId);
      if (currentGeneration !== creationGeneration.current) return;
      pendingCreateRequestId.current = null;
      setPendingCreate(null);
      setCreateUncertain(false);
      window.location.assign(`/brand/campaigns/${encodeURIComponent(id)}/edit?workspace=${encodeURIComponent(workspaceId)}`);
    } catch {
      if (currentGeneration !== creationGeneration.current) return;
      const pending = createSession.hasPendingResult;
      setCreateUncertain(pending);
      setCreateError(pending
        ? "We couldn’t confirm whether the draft was created. Retry the original request to confirm it."
        : "Couldn’t create this draft. Try again.");
      if (!pending) {
        clearBrandCampaignCreateAttempt(campaignCreateStorage(), ownerId, targetWorkspaceId, pendingAttempt.requestId);
        pendingCreateRequestId.current = null;
        setPendingCreate(null);
      }
    } finally {
      if (currentGeneration === creationGeneration.current) setCreating(null);
    }
  }

  const normalizedCampaignSearch = campaignSearch.trim().toLowerCase();
  const visibleCampaigns = visibleLoadedCampaigns.filter((campaign) =>
    (stageFilter === "all" || campaignStage(campaign) === stageFilter) &&
    (kindFilter === "all" || campaign.campaign_type === kindFilter) &&
    campaignMatchesSearch(campaign, normalizedCampaignSearch),
  );
  return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-campaigns ${styles.theme}`}>
    <header className="brand-campaigns__header">
      <img src="/cosign-wordmark-aligned.png" alt="Cosign" />
      <Link className="brand-campaigns__account"
        href={`/app/brand/profile/edit?workspace=${encodeURIComponent(workspaceId)}`}
        aria-label={`Manage ${brandName} brand profile`}>
        <span>{brandName}</span>
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8"
          strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
          <path d="m7 10 5 5 5-5" />
        </svg>
      </Link>
    </header>
    <main className="brand-campaigns__main" aria-busy={!currentWorkspace || state === "loading" || state === "more" || state === "refreshing"}>
      <WorkspacePageHeading className="brand-campaigns__intro" eyebrow="Brand workspace" title="Campaigns"
        actions={currentWorkspace && visibleLoadedCampaigns.length > 0 && <button type="button"
          className="brand-campaigns__refresh" aria-label="Refresh campaigns"
          aria-busy={state === "refreshing"}
          disabled={state === "loading" || state === "more" || state === "refreshing" || !!creating}
          onClick={() => void refreshCampaigns()}>
          {state === "refreshing" ? "Refreshing…" : "Refresh"}
        </button>}/>
      {workspaceOwner && currentWorkspace && <section className="brand-campaigns__launch" aria-labelledby="brand-campaign-create-title">
        <div className="brand-campaigns__launch-copy">
          <h2 id="brand-campaign-create-title">Start a campaign</h2>
          <p>Choose a format to start a draft.</p>
          {inviteOnlyReady && <label className="brand-campaigns__invite-only">
            <input type="checkbox" checked={inviteOnly} disabled={!!creating || createUncertain}
              onChange={(event) => setInviteOnly(event.target.checked)} />
            Invite-only campaign
          </label>}
        </div>
        <div className="brand-campaigns__create">
          {kinds.map(({ key, label }) => <button key={key} type="button" data-format={key}
            aria-label={creating === key ? `Creating ${label} draft` : `Create ${label} draft`}
            aria-busy={creating === key}
            disabled={!createAttemptReady || !!creating || createUncertain}
            onClick={() => void createDraft(key)}>
            <CampaignFormatIcon type={key} />
            <span className="brand-campaigns__create-copy">
              <strong>{label}</strong>
            </span>
            <span className="brand-campaigns__create-mark" aria-hidden="true">
              {creating === key ? "…" : <svg viewBox="0 0 24 24" fill="none" stroke="currentColor"
                strokeWidth="1.8" strokeLinecap="round" aria-hidden="true"><path d="M12 5v14M5 12h14" /></svg>}
            </span>
          </button>)}
        </div>
      </section>}
      {workspaceOwner && currentWorkspace && createError && <p className="brand-campaigns__create-error" role="alert">{createError}</p>}
      {workspaceOwner && currentWorkspace && createUncertain && <button className="brand-campaigns__create-retry" type="button"
        disabled={!!creating} onClick={() => void createDraft(null)}>
        {creating ? "Retrying…" : pendingCreate ? `Retry ${kinds.find(({ key }) => key === pendingCreate.kind)?.label ?? "campaign"} draft creation` : "Retry draft creation"}
      </button>}
      {(state === "loading" || !currentWorkspace) && <p className="brand-campaigns__message brand-campaigns__message--loading"
        role="status" aria-live="polite">
        Loading campaigns…
      </p>}
      {state === "error" && <div className="brand-campaigns__message brand-campaigns__message--error" role="alert">
        <p>Campaigns couldn't load.</p>
        <button type="button" onClick={() => { setState("loading"); setRetry((value) => value + 1); }}>
          Try again
        </button>
      </div>}
      {state === "ready" && currentWorkspace && visibleLoadedCampaigns.length === 0 &&
        <div className="brand-campaigns__message brand-campaigns__message--empty" role="status">
          <p>{workspaceOwner ? "No campaigns yet." : "No assigned campaigns."}</p>
        </div>}
      {state === "refreshing" && visibleLoadedCampaigns.length > 0 && <p
        className="brand-campaigns__refresh-status" role="status" aria-live="polite">Refreshing campaign status…</p>}
      {state === "refresh_error" && <div className="brand-campaigns__refresh-error" role="alert">
        <p>Couldn’t refresh campaigns. Showing the last loaded results.</p>
        <button type="button" disabled={!!creating}
          onClick={() => void refreshCampaigns()}>Retry refresh</button>
      </div>}
      {state !== "loading" && state !== "error" && currentWorkspace && visibleLoadedCampaigns.length > 0 && <section
        className="brand-campaigns__filters" aria-label="Find campaigns">
        <label className="brand-campaigns__search">
          <span>Search</span>
          <span className="brand-campaigns__search-field">
            <svg className="brand-campaigns__search-icon" viewBox="0 0 24 24" fill="none"
              stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" aria-hidden="true">
              <circle cx="10.8" cy="10.8" r="6.8" />
              <path d="m16 16 4.5 4.5" />
            </svg>
            <input type="search" aria-label="Search loaded campaigns"
              aria-describedby="brand-campaign-search-help"
              placeholder="Title, format, or terms"
              value={campaignSearch} onChange={(event) => setCampaignSearch(event.target.value)} />
            {campaignSearch && <button type="button" aria-label="Clear campaign search"
              onClick={() => setCampaignSearch("")}>×</button>}
          </span>
        </label>
        <p id="brand-campaign-search-help" className={styles.visuallyHidden}>
          Search applies to loaded campaigns. Load more for older results.
        </p>
        <div className="brand-campaigns__filter-row brand-campaigns__status-filters"
          role="group" aria-label="Campaign status">
          <span className="brand-campaigns__filter-label" aria-hidden="true">Status</span>
          <button type="button" aria-pressed={stageFilter === "all"}
            onClick={() => setStageFilter("all")}>All</button>
          {campaignStages.map((stage) => <button key={stage.key} type="button"
            aria-pressed={stageFilter === stage.key}
            onClick={() => setStageFilter(stage.key)}>{stage.label}</button>)}
        </div>
        <div className="brand-campaigns__filter-row brand-campaigns__format-filters"
          role="group" aria-label="Campaign format">
          <span className="brand-campaigns__filter-label" aria-hidden="true">Format</span>
          <button type="button" aria-pressed={kindFilter === "all"}
            onClick={() => setKindFilter("all")}>All formats</button>
          {kinds.map(({ key, label }) => <button key={key} type="button"
            aria-pressed={kindFilter === key}
            onClick={() => setKindFilter(key)}>{label}</button>)}
        </div>
        <p className="brand-campaigns__filter-count" role="status" aria-live="polite">
          {visibleCampaigns.length} shown of {visibleLoadedCampaigns.length} loaded
        </p>
      </section>}
      {state !== "loading" && state !== "error" && currentWorkspace && visibleLoadedCampaigns.length > 0 && visibleCampaigns.length === 0 &&
        <div className="brand-campaigns__message brand-campaigns__filtered-empty" role="status">
          <p>No loaded campaigns match.</p>
          {visibleCursor && <p>Load more to search older campaigns.</p>}
          <button type="button" onClick={() => {
            setCampaignSearch("");
            setStageFilter("all");
            setKindFilter("all");
          }}>
            Clear search and filters
          </button>
        </div>}
      {state !== "loading" && state !== "error" && currentWorkspace && campaignStages.map((stage) => {
        const entries = visibleCampaigns.filter((campaign) => campaignStage(campaign) === stage.key);
        if (entries.length === 0) return null;
        return <section className={`brand-campaigns__group brand-campaigns__group--${stage.key}`}
          key={stage.key} aria-labelledby={`brand-campaign-stage-${stage.key}`}>
          <div className="brand-campaigns__group-heading">
            <h2 id={`brand-campaign-stage-${stage.key}`}>{stage.label}</h2>
            <span className="brand-campaigns__group-count">
              {entries.length}
            </span>
          </div>
          <div className="brand-campaigns__cards">{entries.map((campaign) => {
            const editMode = brandCampaignEditorMode(workspaceOwner, campaign.campaign_type, campaign.campaign_state, campaign);
            const canReview = campaign.visibility === "public" && campaign.published_version !== null &&
              (workspaceOwner || campaign.review_applications_visible === true);
            const canViewBudget = workspaceOwner || campaign.budget_visible === true;
            const editLabel = campaign.published_version === null ? "Continue draft" : editMode === "owner" ? "Edit listing" : "Edit draft";
            return <article className={`brand-campaigns__card brand-campaigns__card--${campaign.campaign_type}`}
              key={campaign.campaign_id}
              aria-labelledby={`brand-campaign-title-${campaign.campaign_id}`}>
              <div className="brand-campaigns__strip">
                <span>{kinds.find((kind) => kind.key === campaign.campaign_type)?.label}
                  {campaign.visibility === "invite_only" && <span className="brand-campaigns__visibility">Invite-only</span>}
                </span>
                <span className="brand-campaigns__state" data-state={campaign.campaign_state}>
                  {stateLabel(campaign)}
                </span>
                {campaign.visibility === "public" && campaign.published_version !== null &&
                  <span className="brand-campaigns__intake">{campaignIntakeLabel(
                    campaign.application_intake, campaign.applications_close_at,
                  )}</span>}
              </div>
              <div className="brand-campaigns__card-body">
                <div className="brand-campaigns__card-details">
                  <h3 id={`brand-campaign-title-${campaign.campaign_id}`}>{campaign.title || "Untitled draft"}</h3>
                  {campaign.published_version !== null &&
                    campaign.latest_version > campaign.published_version &&
                    <p className="brand-campaigns__draft-note">Unpublished edits
                      {campaign.latest_draft_title !== campaign.title &&
                        campaign.latest_draft_title && <> · {campaign.latest_draft_title}</>}
                    </p>}
                  {canViewBudget && <p className="brand-campaigns__pay">{compensation(campaign)}</p>}
                  {campaign.deliverables_summary &&
                    <p className="brand-campaigns__summary">{campaign.deliverables_summary}</p>}
                </div>
                <div className="brand-campaigns__card-footer">
                  {canReview && <div className="brand-campaigns__card-stats">
                    <span>{campaign.applicant_count} {campaign.applicant_count === 1 ? "applicant" : "applicants"}</span>
                    {campaign.pending_review_count > 0 && <span className="has-review">
                      {campaign.pending_review_count} awaiting review
                    </span>}
                  </div>}
                  <div className="brand-campaigns__card-actions">
                    <Link className="brand-campaigns__edit-link"
                      aria-label={`Open overview for ${campaign.title || "Untitled campaign"}`}
                      href={`/brand/campaigns/${encodeURIComponent(campaign.campaign_id)}?workspace=${encodeURIComponent(workspaceId)}`}>
                      Open overview
                    </Link>
                    {editMode && <Link className="brand-campaigns__edit-link"
                      aria-label={`${editLabel} for ${campaign.title || "Untitled campaign"}`}
                      href={`/brand/campaigns/${encodeURIComponent(campaign.campaign_id)}/edit?workspace=${encodeURIComponent(workspaceId)}`}>
                      {editLabel}
                    </Link>}
                    {canReview && <Link className="brand-campaigns__applicant-link"
                      aria-label={campaign.pending_review_count > 0
                        ? `Review applicants for ${campaign.title || "Untitled campaign"}; ${campaign.pending_review_count} need review`
                        : `View applicants for ${campaign.title || "Untitled campaign"}`}
                      href={`/brand/campaigns/${encodeURIComponent(campaign.campaign_id)}/applicants?workspace=${encodeURIComponent(workspaceId)}`}>
                      {campaign.pending_review_count > 0 ? "Review applicants" : "View applicants"}
                    </Link>}
                    {inviteOnlyReady && workspaceOwner && campaign.visibility === "invite_only" &&
                      campaign.campaign_state === "published" && <Link className="brand-campaigns__applicant-link"
                        href={`/brand/creators?workspace=${encodeURIComponent(workspaceId)}`}>
                        Find Creators
                      </Link>}
                  </div>
                </div>
              </div>
            </article>;
          })}</div>
        </section>;
      })}
      {state === "more_error" && <p className="brand-campaigns__more-error" role="alert">
        More campaigns couldn't load.
      </p>}
      {visibleCursor && state !== "loading" && state !== "error" && currentWorkspace && <button type="button" className="brand-campaigns__more"
        aria-busy={state === "more"} disabled={state === "more" || state === "refreshing"} onClick={loadMore}>
        {state === "more" ? "Loading campaigns…" : state === "more_error"
          ? "Retry loading more campaigns" : "Load more campaigns"}
      </button>}
    </main>
    <DeskNavigation role="brand" current="Campaigns" workspaceId={workspaceId} identityName={brandName}
      ready={{ Desk: deskReady, Campaigns: true, Creators: creatorsReady,
        Contracts: contractsReady, Inbox: inboxReady }}/>
  </div>;
}
