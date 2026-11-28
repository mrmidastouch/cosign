"use client";

import Link from "next/link";
import { useEffect, useMemo, useRef, useState } from "react";
import { ApplicationPassSession } from "@/lib/application-pass-session";
import { ApplicationAcceptSession } from "@/lib/application-accept-session";
import { ApplicationReviewSession } from "@/lib/application-review-session";
import { applyApplicantStateToList } from "@/lib/brand-applicant-list-state";
import { applicantBoundary, refreshApplicantPages } from "@/lib/brand-applicant-page-refresh";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";
import { useProductAnalytics } from "@/components/analytics/product-analytics-provider";
import {
  acceptBrandApplication, applicantBriefConfirmedForDecision,
  getBrandApplicantDetail, isBrandApplicantAccessError,
  listBrandApplicantPage, loadBrandApplicantBrief,
  loadBrandApplicationState, markBrandApplicationUnderReview, passBrandApplication,
  getAcceptedApplicationDealId, signApplicantAvatar, signApplicantAvatars,
  type ApplicantCursor, type ApplicantFilter, type ApplicantPage, type BrandApplicant,
  type BrandApplicantBrief,
} from "@/lib/supabase/brand-applicants";
import { BrandCampaignNavigation } from "./brand-campaign-navigation";
import { accountAgeLabel, creatorAccountSetupLabel } from "@/lib/ugc-account-requirements";
import styles from "./brand-applicants.module.css";

const filters: { value: ApplicantFilter; label: string }[] = [
  { value: "all", label: "All" },
  { value: "to_review", label: "To review" },
  { value: "under_review", label: "In review" },
  { value: "accepted", label: "Accepted" },
  { value: "passed", label: "Passed" },
];
const kinds = { tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads" };
const states: Record<BrandApplicant["application_state"], string> = {
  submitted: "Submitted", under_review: "Under review", accepted: "Accepted",
  passed: "Passed", withdrawn_by_creator: "Withdrawn", campaign_closed: "Campaign closed",
};

function safeWorkUrl(value: string): string | null {
  try {
    const url = new URL(value);
    return url.protocol === "https:" || url.protocol === "http:" ? url.href : null;
  } catch { return null; }
}

function AccountEvidence({ applicant }: { applicant: BrandApplicant }) {
  return <section className="brand-applicants__section">
    <h3>Selected accounts</h3>
    {applicant.selected_accounts.length === 0
      ? <p>No account selected for this application.</p>
      : <ul className="brand-applicants__accounts">
        {applicant.selected_accounts.map((account) => <li key={`${account.platform}-${account.position}`}>
          <strong>{account.platform.replaceAll("_", " ")}</strong>
          <span>{account.display_handle || "Handle unavailable"}</span>
          <small>{account.ownership_verified_at ? "Ownership verified" : "Ownership not verified"}
            {` · ${account.state.replaceAll("_", " ")}`}</small>
        </li>)}
      </ul>}
  </section>;
}

function BriefField({ label, value }: { label: string; value: string | null | undefined }) {
  if (!value?.trim()) return null;
  return <div className="brand-applicants__brief-field">
    <dt>{label}</dt><dd>{value}</dd>
  </div>;
}

function briefMoney(amount: number | null, currency: string | null): string | null {
  if (amount === null) return null;
  const value = amount / 100;
  if (!currency) return value.toLocaleString(undefined, { maximumFractionDigits: 2 });
  try {
    return new Intl.NumberFormat(undefined, { style: "currency", currency })
      .format(value);
  } catch {
    return `${value.toLocaleString(undefined, { maximumFractionDigits: 2 })} ${currency}`;
  }
}

function applicationAge(value: string): string {
  const submittedAt = Date.parse(value);
  if (!Number.isFinite(submittedAt)) return "";
  const days = Math.max(0, Math.floor((Date.now() - submittedAt) / 86_400_000));
  if (days === 0) return "Today";
  if (days === 1) return "Yesterday";
  if (days < 14) return `${days} days ago`;
  return new Date(submittedAt).toLocaleDateString(undefined, { month: "short", day: "numeric" });
}

function ApplicantBrief({ brief }: { brief: BrandApplicantBrief }) {
  const dueDate = brief.due_at && Number.isFinite(Date.parse(brief.due_at))
    ? new Date(brief.due_at).toLocaleDateString(undefined,
      { month: "long", day: "numeric", year: "numeric" })
    : null;
  const adBudget = brief.meta_ads?.planned_ad_budget_minor == null ? null
    : briefMoney(brief.meta_ads.planned_ad_budget_minor,
      brief.meta_ads.ad_budget_currency_code);
  return <section className="brand-applicants__brief" aria-labelledby="applicant-brief-title">
    <div className="brand-applicants__brief-heading">
      <h3 id="applicant-brief-title">Campaign brief</h3>
      <span>Version {brief.campaign_version}</span>
    </div>
    {brief.title && <h4 className="brand-applicants__brief-title">{brief.title}</h4>}
    <dl className="brand-applicants__brief-fields">
      <BriefField label="Overview" value={brief.brief} />
      <BriefField label={brief.kind === "meta_ads" ? "Campaign goal" : "Requirements"}
        value={brief.requirements} />
      <BriefField label="Deliverables" value={brief.deliverables_summary} />
      <BriefField label="Usage rights" value={brief.rights_summary} />
      <BriefField label="Account requirements" value={brief.account_requirements} />
      <BriefField label="Two-account platform requirements"
        value={brief.required_two_account_platforms.length
          ? brief.required_two_account_platforms.map((platform) => platform.replaceAll("_", " ")).join(", ")
          : null} />
      <BriefField label="Flat fee" value={briefMoney(brief.flat_pay_minor, brief.currency_code)} />
      <BriefField label="Commission" value={brief.commission_terms} />
      <BriefField label="Product terms" value={brief.product_terms} />
      <BriefField label="Reimbursement" value={brief.reimbursement_terms} />
      <BriefField label="Due date" value={dueDate} />
    </dl>
    {brief.deliverable_items.length > 0 && <div className="brand-applicants__brief-subsection">
      <h4>Deliverable checklist</h4>
      <ol className="brand-applicants__brief-list">
        {brief.deliverable_items.map((item) => <li key={item.id}>
          <strong>{item.title}</strong>
          {item.instructions && <p>{item.instructions}</p>}
        </li>)}
      </ol>
    </div>}
    {brief.examples.length > 0 && <div className="brand-applicants__brief-subsection">
      <h4>Reference examples</h4>
      <ul className="brand-applicants__brief-list">
        {brief.examples.map((example) => {
          const url = example.reference_url ? safeWorkUrl(example.reference_url) : null;
          return <li key={example.position}>
            {url ? <a href={url} target="_blank" rel="noopener noreferrer">
              Reference {example.position}</a> : <strong>Reference {example.position}</strong>}
            {example.note && <p>{example.note}</p>}
          </li>;
        })}
      </ul>
    </div>}
    {brief.shop && <div className="brand-applicants__brief-subsection">
      <h4>TikTok Shop</h4>
      <dl className="brand-applicants__brief-fields">
        <BriefField label="Product" value={brief.shop.product_name} />
        <BriefField label="Product page" value={brief.shop.shop_product_url} />
        <BriefField label="Product video" value={brief.shop.product_video_url} />
      </dl>
      {brief.shop.image_urls.length > 0 && <div className="brand-applicants__brief-images">
        {brief.shop.image_urls.map((url, index) => <a href={url} target="_blank"
          rel="noopener noreferrer" key={url} aria-label={`Open product image ${index + 1}`}>
          <img src={url} alt={`Campaign product ${index + 1}`} loading="lazy" />
        </a>)}
      </div>}
    </div>}
    {brief.ugc && <div className="brand-applicants__brief-subsection">
      <h4>Creator-made content</h4>
      <dl className="brand-applicants__brief-fields">
        <BriefField label="Posting model" value={brief.ugc.posting_model} />
        <BriefField label="Required platform" value={brief.ugc.required_platform} />
        <BriefField label="Creator account" value={creatorAccountSetupLabel(brief.ugc.creator_account_setup)} />
        <BriefField label="Minimum followers" value={brief.ugc.follower_minimum == null
          ? null : new Intl.NumberFormat("en-US").format(brief.ugc.follower_minimum)} />
        <BriefField label="Minimum account age" value={accountAgeLabel(brief.ugc.account_age_minimum)} />
        <BriefField label="Usage terms" value={brief.ugc.usage_terms} />
        <BriefField label="Revision rounds" value={brief.ugc.revision_rounds == null
          ? null : String(brief.ugc.revision_rounds)} />
      </dl>
    </div>}
    {brief.meta_ads && <div className="brand-applicants__brief-subsection">
      <h4>Meta Ads</h4>
      <dl className="brand-applicants__brief-fields">
        <BriefField label="Creative scope" value={brief.meta_ads.creative_scope} />
        <BriefField label="Planned ad budget" value={adBudget} />
        <BriefField label="Usage terms" value={brief.meta_ads.usage_terms} />
      </dl>
    </div>}
  </section>;
}

export function BrandApplicants({ campaignId, workspaceId, userId, campaignVersion,
  campaignTitle, campaignKind, campaignStatus, canViewBudget, campaignCompensation, campaignImageUrl,
  campaignDeliverablesSummary, campaignApplicantCount,
  brandName, appearance, ready, initialSelected }: {
    campaignId: string;
    workspaceId: string;
    userId: string;
    campaignVersion: number;
    campaignTitle: string;
    campaignKind: keyof typeof kinds;
    campaignStatus: string;
    canViewBudget: boolean;
    campaignCompensation: string | null;
    campaignImageUrl?: string | null;
    campaignDeliverablesSummary?: string | null;
    campaignApplicantCount?: number | null;
    brandName: string;
    appearance: "light" | "dark" | "system";
    ready: Record<string, boolean>;
    initialSelected?: BrandApplicant;
  }) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const withOwner = <T,>(request: (ownerClient: typeof client, accessToken: string) => Promise<T>) =>
    runWithOwnerAccess(client, userId, request);
  const productAnalytics = useProductAnalytics();
  const [query, setQuery] = useState("");
  const [search, setSearch] = useState("");
  const searchInputRef = useRef<HTMLInputElement>(null);
  const [filter, setFilter] = useState<ApplicantFilter>("all");
  const [applicants, setApplicants] = useState<BrandApplicant[]>([]);
  const [cursor, setCursor] = useState<ApplicantCursor | null>(null);
  const [status, setStatus] = useState<"loading" | "ready" | "error" | "more" | "more_error">("loading");
  const [listAccessDenied, setListAccessDenied] = useState(false);
  const [loadedQueryKey, setLoadedQueryKey] = useState("");
  const [retry, setRetry] = useState(0);
  const [selected, setSelected] = useState<BrandApplicant | null>(null);
  const [brief, setBrief] = useState<BrandApplicantBrief | null>(null);
  const [briefStatus, setBriefStatus] = useState<"idle" | "loading" | "ready" | "error">("idle");
  const [briefRetry, setBriefRetry] = useState(0);
  const [acceptedDealIds, setAcceptedDealIds] = useState<Record<string, string>>({});
  const [conversationLookup, setConversationLookup] = useState<"idle" | "loading" | "missing" | "error">("idle");
  const [conversationRetry, setConversationRetry] = useState(0);
  const [avatar, setAvatar] = useState<string | null>(null);
  const [queueAvatars, setQueueAvatars] = useState<Record<string, string>>({});
  const [selectedPanel, setSelectedPanel] = useState<"application" | "profile">("application");
  const [passConfirm, setPassConfirm] = useState(false);
  const [passUncertain, setPassUncertain] = useState(false);
  const [passError, setPassError] = useState<string | null>(null);
  const [reviewUncertain, setReviewUncertain] = useState(false);
  const [reviewError, setReviewError] = useState<string | null>(null);
  const [acceptConfirm, setAcceptConfirm] = useState(false);
  const [acceptUncertain, setAcceptUncertain] = useState(false);
  const [acceptError, setAcceptError] = useState<string | null>(null);
  const [decisionRefreshRequired, setDecisionRefreshRequired] = useState(false);
  const [selectedRefreshFailed, setSelectedRefreshFailed] = useState(false);
  const [busyApplicants, setBusyApplicants] = useState<ReadonlySet<string>>(() => new Set());
  const liveRefresh = useRef<() => void>(() => {});
  const activeApplicantId = useRef<string | null>(null);
  const selectedRef = useRef(selected);
  selectedRef.current = selected;
  const applicationStateRef = useRef<HTMLParagraphElement>(null);
  const acceptedOutcomeRef = useRef<HTMLDivElement>(null);
  const openedDeepLink = useRef<string | null>(null);
  const generation = useRef(0);
  const ownerGeneration = useRef(0);
  const loadedThrough = useRef<{ key: string; cursor: ApplicantCursor | null } | null>(null);
  const normalizedUserId = userId.toLowerCase();
  const [verifiedOwnerId, setVerifiedOwnerId] = useState<string | null>(null);
  const [ownerSessionState, setOwnerSessionState] = useState<"checking" | "ready" | "unavailable">("checking");
  const currentOwner = ownerSessionState === "ready" && verifiedOwnerId === normalizedUserId;
  const requestContext = `${userId}:${workspaceId}:${campaignId}`;
  const requestContextRef = useRef(requestContext);
  requestContextRef.current = requestContext;
  const passSessions = useRef(new Map<string, ApplicationPassSession>());
  const acceptSessions = useRef(new Map<string, ApplicationAcceptSession>());
  const reviewSessions = useRef(new Map<string, ApplicationReviewSession>());
  const briefCache = useRef(new Map<string, BrandApplicantBrief>());
  const decisionInFlight = useRef(new Set<string>());
  const acceptedAnalyticsTracked = useRef(new Set<string>());
  const hasSearchOrFilter = search.length > 0 || filter !== "all";
  const hasControlsToReset = query.length > 0 || hasSearchOrFilter;
  const searchNotApplied = query.trim() !== search;
  const queryKey = `${campaignId}:${workspaceId}:${campaignVersion}:${filter}:${search}`;
  const canShowApplicants = currentOwner && loadedQueryKey === queryKey;
  const actionBusy = currentOwner && selected !== null && busyApplicants.has(selected.application_id);
  const canAcceptSelected = currentOwner && selected !== null && applicantBriefConfirmedForDecision(
    brief, briefStatus, campaignId, selected.campaign_version,
  );
  const selectedBrief = brief?.campaign_id === campaignId && brief.campaign_version === selected?.campaign_version
    ? brief : null;
  const headingMatchesSelection = selected?.campaign_version === campaignVersion;
  const selectedCompensation = selectedBrief
    ? selectedBrief.can_view_budget ? [briefMoney(selectedBrief.flat_pay_minor, selectedBrief.currency_code),
      selectedBrief.commission_terms, selectedBrief.product_terms, selectedBrief.reimbursement_terms]
      .filter((part): part is string => !!part?.trim()).join(" · ") || "To be agreed" : null
    : headingMatchesSelection ? campaignCompensation : null;
  const showDecision = currentOwner && selected !== null && (
    selected.application_state === "accepted"
    || ["submitted", "under_review"].includes(selected.application_state)
    || acceptError !== null || passError !== null || reviewError !== null
    || acceptUncertain || passUncertain || reviewUncertain
    || decisionRefreshRequired
  );

  useEffect(() => {
    let active = true;
    let observedOwnerId: string | null | undefined;
    let validatedOwnerId: string | null = null;
    let ownerValidationGeneration = 0;

    const clearOwnerData = () => {
      ownerGeneration.current++;
      generation.current++;
      activeApplicantId.current = null;
      openedDeepLink.current = null;
      decisionInFlight.current.clear();
      passSessions.current.clear();
      acceptSessions.current.clear();
      reviewSessions.current.clear();
      briefCache.current.clear();
      acceptedAnalyticsTracked.current.clear();
      setVerifiedOwnerId(null);
      setApplicants([]);
      setCursor(null);
      loadedThrough.current = null;
      setStatus("loading");
      setListAccessDenied(false);
      setLoadedQueryKey("");
      setSelected(null);
      setBrief(null);
      setBriefStatus("idle");
      setAcceptedDealIds({});
      setConversationLookup("idle");
      setAvatar(null);
      setQueueAvatars({});
      setSelectedPanel("application");
      setPassConfirm(false);
      setPassUncertain(false);
      setPassError(null);
      setReviewUncertain(false);
      setReviewError(null);
      setAcceptConfirm(false);
      setAcceptUncertain(false);
      setAcceptError(null);
      setDecisionRefreshRequired(false);
      setSelectedRefreshFailed(false);
      setBusyApplicants(new Set());
      setQuery("");
      setSearch("");
      setFilter("all");
    };

    const verifyOwner = (sessionOwnerId: string) => {
      const request = ++ownerValidationGeneration;
      setOwnerSessionState("checking");
      queueMicrotask(() => {
        void client.auth.getUser().then(({ data, error }) => {
          if (!active || request !== ownerValidationGeneration) return;
          const actualOwnerId = data.user?.id.toLowerCase() ?? null;
          if (error || actualOwnerId !== normalizedUserId || actualOwnerId !== sessionOwnerId) {
            validatedOwnerId = null;
            clearOwnerData();
            setOwnerSessionState("unavailable");
            return;
          }
          validatedOwnerId = actualOwnerId;
          setVerifiedOwnerId(actualOwnerId);
          setOwnerSessionState("ready");
        }, () => {
          if (!active || request !== ownerValidationGeneration) return;
          validatedOwnerId = null;
          clearOwnerData();
          setOwnerSessionState("unavailable");
        });
      });
    };

    const handleSessionChange = (sessionOwnerId: string | null) => {
      const nextOwnerId = sessionOwnerId?.toLowerCase() ?? null;
      if (observedOwnerId !== nextOwnerId) {
        observedOwnerId = nextOwnerId;
        validatedOwnerId = null;
        clearOwnerData();
      }
      if (nextOwnerId !== normalizedUserId) {
        ownerValidationGeneration++;
        setOwnerSessionState("unavailable");
        return;
      }
      if (validatedOwnerId === normalizedUserId) return;
      verifyOwner(nextOwnerId);
    };

    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      handleSessionChange(session?.user.id ?? null);
    });
    return () => {
      active = false;
      ownerValidationGeneration++;
      ownerGeneration.current++;
      generation.current++;
      subscription.unsubscribe();
    };
  }, [client, normalizedUserId]);

  useEffect(() => {
    if (!currentOwner) return;
    let active = true;
    const current = ++generation.current;
    setStatus("loading");
    setListAccessDenied(false);
    const through = loadedThrough.current?.key === queryKey ? loadedThrough.current.cursor : null;
    if (loadedThrough.current?.key !== queryKey) setCursor(null);
    const isCurrent = () => active && generation.current === current;
    refreshApplicantPages(through, async (before) => {
      // Include the version each Creator actually saw, not just the latest brief.
      const page = await withOwner((ownerClient) => listBrandApplicantPage(ownerClient, campaignId, {
        version: null, filter, search, before,
      }));
      return { items: page.applicants, nextCursor: page.nextCursor };
    }, isCurrent).then(async (page) => {
      if (!active || generation.current !== current) return;
      if (!page) return;
      setApplicants(page.items);
      setCursor(page.nextCursor);
      loadedThrough.current = { key: queryKey, cursor: applicantBoundary(page.items) };
      setLoadedQueryKey(queryKey);
      setStatus("ready");
      await reconcileSelectedApplicant();
    }, (cause: unknown) => {
      if (!active || generation.current !== current) return;
      if (cause instanceof OwnerSessionMismatchError || isBrandApplicantAccessError(cause)) {
        clearApplicantAccess();
        return;
      }
      setStatus("error");
    });
    return () => { active = false; };
  }, [client, campaignId, campaignVersion, currentOwner, filter, search, retry, queryKey]);

  useEffect(() => {
    if (!currentOwner || applicants.length === 0) {
      setQueueAvatars({});
      return;
    }
    let active = true;
    const ownerGenerationAtRequest = ownerGeneration.current;
    void signApplicantAvatars(client, applicants).then((urls) => {
      if (active && ownerGenerationAtRequest === ownerGeneration.current) setQueueAvatars(urls);
    });
    return () => { active = false; };
  }, [applicants, client, currentOwner]);

  useEffect(() => {
    if (!currentOwner) return;
    let active = true;
    let timer: number | null = null;
    const run = () => {
      timer = null;
      if (active && currentOwner && document.visibilityState === "visible") liveRefresh.current();
    };
    const schedule = () => {
      if (!active || document.visibilityState !== "visible" || timer !== null) return;
      timer = window.setTimeout(run, 180);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") schedule();
    };
    const unsubscribe = subscribeToMyNotificationChanges(client, userId, schedule, schedule);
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
  }, [client, currentOwner, userId]);

  liveRefresh.current = () => {
    if (!currentOwner) return;
    // A fresh query supersedes an in-flight list or load-more request.
    setStatus("loading");
    setRetry((value) => value + 1);
  };

  function closeSelectedApplicant() {
    activeApplicantId.current = null;
    setDecisionRefreshRequired(false);
    setSelected(null);
  }

  function clearApplicantAccess() {
    generation.current++;
    ownerGeneration.current++;
    briefCache.current.clear();
    decisionInFlight.current.clear();
    passSessions.current.clear();
    acceptSessions.current.clear();
    reviewSessions.current.clear();
    setApplicants([]);
    setQueueAvatars({});
    setBrief(null);
    setBriefStatus("idle");
    setAcceptedDealIds({});
    setBusyApplicants(new Set());
    setCursor(null);
    loadedThrough.current = null;
    setLoadedQueryKey("");
    setListAccessDenied(true);
    setStatus("error");
    closeSelectedApplicant();
  }

  async function reconcileSelectedApplicant() {
    if (!currentOwner) return;
    const applicationId = activeApplicantId.current;
    if (!applicationId) return;
    const selectionAtRequest = selectedRef.current;
    if (selectionAtRequest?.application_id !== applicationId) return;
    const context = requestContext;
    const currentGeneration = generation.current;
    const currentOwnerGeneration = ownerGeneration.current;
    setSelectedRefreshFailed(false);
    try {
      const current = await withOwner((ownerClient) => getBrandApplicantDetail(ownerClient, campaignId, applicationId));
      if (activeApplicantId.current !== applicationId
          || generation.current !== currentGeneration
          || ownerGeneration.current !== currentOwnerGeneration
          || selectedRef.current !== selectionAtRequest
          || requestContextRef.current !== context) return;
      if (!current || current.campaign_id !== campaignId.toLowerCase()
          || current.campaign_version < 1) {
        setApplicants((rows) => rows.filter((row) => row.application_id !== applicationId));
        closeSelectedApplicant();
        return;
      }
      setSelected((row) => row === selectionAtRequest ? current : row);
      setDecisionRefreshRequired(false);
      setApplicants((rows) => {
        const exists = rows.some((row) => row.application_id === applicationId);
        if (!exists) return rows;
        const matchesFilter = filter === "all"
          || (filter === "to_review"
            ? current.application_state === "submitted"
              || current.application_state === "under_review"
            : filter === current.application_state);
        return matchesFilter
          ? rows.map((row) => row.application_id === applicationId ? current : row)
          : rows.filter((row) => row.application_id !== applicationId);
      });
    } catch (cause) {
      if (activeApplicantId.current !== applicationId
          || generation.current !== currentGeneration
          || ownerGeneration.current !== currentOwnerGeneration
          || requestContextRef.current !== context) return;
      if (cause instanceof OwnerSessionMismatchError || isBrandApplicantAccessError(cause)) {
        clearApplicantAccess();
      } else if (selectedRef.current === selectionAtRequest) {
        setSelectedRefreshFailed(true);
      }
    }
  }

  useEffect(() => {
    if (!currentOwner || !selected) {
      setBrief(null);
      setBriefStatus("idle");
      return;
    }
    const currentOwnerGeneration = ownerGeneration.current;
    const applicant = selected;
    const key = `${campaignId}:${applicant.application_id}:${applicant.campaign_version}`;
    const cached = briefCache.current.get(key);
    if (cached) {
      setBrief(cached);
      setBriefStatus("ready");
      return;
    }
    let active = true;
    setBrief(null);
    setBriefStatus("loading");
    void withOwner((ownerClient, token) => loadBrandApplicantBrief(ownerClient, campaignId, workspaceId,
      applicant.application_id, applicant.campaign_version, userId, canViewBudget, token)).then((data) => {
      if (!active || currentOwnerGeneration !== ownerGeneration.current) return;
      briefCache.current.set(key, data);
      setBrief(data);
      setBriefStatus("ready");
    }, (cause: unknown) => {
      if (!active || currentOwnerGeneration !== ownerGeneration.current) return;
      if (cause instanceof OwnerSessionMismatchError || isBrandApplicantAccessError(cause)) clearApplicantAccess();
      else setBriefStatus("error");
    });
    return () => { active = false; };
  }, [client, campaignId, currentOwner, workspaceId, userId, canViewBudget, selected?.application_id,
    selected?.campaign_version, briefRetry]);

  useEffect(() => {
    if (!currentOwner || !selected) return;
    const currentOwnerGeneration = ownerGeneration.current;
    setAvatar(null);
    let active = true;
    void signApplicantAvatar(client, selected).then((url) => {
      if (active && currentOwnerGeneration === ownerGeneration.current) setAvatar(url);
    });
    if (selected.application_state === "accepted") {
      const knownDealId = acceptedDealIds[selected.application_id];
      if (knownDealId) {
        setConversationLookup("idle");
      } else {
        setConversationLookup("loading");
        void withOwner((ownerClient) => getAcceptedApplicationDealId(ownerClient, selected.application_id, campaignId, workspaceId))
          .then((dealId) => {
            if (!active || currentOwnerGeneration !== ownerGeneration.current) return;
            if (dealId) {
              setAcceptedDealIds((current) => ({ ...current, [selected.application_id]: dealId }));
              setConversationLookup("idle");
            } else {
              setConversationLookup("missing");
            }
          }, (cause: unknown) => {
            if (!active || currentOwnerGeneration !== ownerGeneration.current) return;
            if (cause instanceof OwnerSessionMismatchError) clearApplicantAccess();
            else setConversationLookup("error");
          });
      }
    } else {
      setConversationLookup("idle");
    }
    return () => { active = false; };
  }, [client, currentOwner, selected, campaignId, workspaceId, acceptedDealIds, conversationRetry]);

  useEffect(() => {
    if (!currentOwner || !initialSelected
        || openedDeepLink.current === initialSelected.application_id) return;
    openedDeepLink.current = initialSelected.application_id;
    openApplicant(initialSelected);
  }, [currentOwner, initialSelected]);

  useEffect(() => {
    if (!canShowApplicants) return;
    if (selected && applicants.some((row) => row.application_id === selected.application_id)) return;
    if (initialSelected && selected?.application_id === initialSelected.application_id) return;
    const first = applicants[0];
    if (first) openApplicant(first);
    else {
      activeApplicantId.current = null;
      setSelected(null);
    }
  }, [applicants, canShowApplicants, initialSelected, selected?.application_id]);

  async function loadMore() {
    if (!currentOwner || !cursor || status === "more") return;
    const current = generation.current;
    const currentOwnerGeneration = ownerGeneration.current;
    setStatus("more");
    try {
      const page: ApplicantPage = await withOwner((ownerClient) => listBrandApplicantPage(ownerClient, campaignId, {
        version: null, filter, search, before: cursor,
      }));
      if (current !== generation.current || currentOwnerGeneration !== ownerGeneration.current) return;
      setApplicants((previous) => {
        const seen = new Set(previous.map((item) => item.application_id));
        return [...previous, ...page.applicants.filter((item) => !seen.has(item.application_id))];
      });
      setCursor(page.nextCursor);
      if (page.applicants.length) loadedThrough.current = { key: queryKey, cursor: applicantBoundary(page.applicants) };
      setStatus("ready");
      await reconcileSelectedApplicant();
    } catch (cause) {
      if (current !== generation.current || currentOwnerGeneration !== ownerGeneration.current) return;
      if (cause instanceof OwnerSessionMismatchError || isBrandApplicantAccessError(cause)) clearApplicantAccess();
      else setStatus("more_error");
    }
  }

  function refreshApplicants() {
    if (!currentOwner || status === "loading" || status === "more") return;
    setStatus("loading");
    setRetry((value) => value + 1);
  }

  function clearSearchAndFilters() {
    setQuery("");
    setSearch("");
    setFilter("all");
    searchInputRef.current?.focus();
  }

  function openApplicant(applicant: BrandApplicant) {
    if (!currentOwner) return;
    activeApplicantId.current = applicant.application_id;
    setSelected(applicant);
    setSelectedPanel("application");
    setSelectedRefreshFailed(false);
    setPassConfirm(false);
    setPassError(null);
    setPassUncertain(passSessions.current.get(applicant.application_id)?.hasPendingResult ?? false);
    setReviewError(null);
    setReviewUncertain(reviewSessions.current.get(applicant.application_id)?.hasPendingResult ?? false);
    setAcceptConfirm(false);
    setAcceptError(null);
    setAcceptUncertain(acceptSessions.current.get(applicant.application_id)?.hasPendingResult ?? false);
    setDecisionRefreshRequired(false);
    setConversationLookup("idle");
  }

  function passSessionFor(applicant: BrandApplicant): ApplicationPassSession {
    const applicationId = applicant.application_id;
    let session = passSessions.current.get(applicationId);
    if (!session) {
      session = new ApplicationPassSession(
        (attempt) => withOwner((ownerClient) => passBrandApplication(ownerClient, attempt)),
        () => withOwner((ownerClient) => loadBrandApplicationState(ownerClient, applicationId, campaignId,
          applicant.campaign_version)),
      );
      passSessions.current.set(applicationId, session);
    }
    return session;
  }

  function acceptSessionFor(applicant: BrandApplicant): ApplicationAcceptSession {
    const applicationId = applicant.application_id;
    let session = acceptSessions.current.get(applicationId);
    if (!session) {
      session = new ApplicationAcceptSession(
        (attempt) => withOwner((ownerClient) => acceptBrandApplication(ownerClient, attempt)),
        () => withOwner((ownerClient) => loadBrandApplicationState(ownerClient, applicationId, campaignId,
          applicant.campaign_version)),
      );
      acceptSessions.current.set(applicationId, session);
    }
    return session;
  }

  function reviewSessionFor(applicant: BrandApplicant): ApplicationReviewSession {
    const applicationId = applicant.application_id;
    let session = reviewSessions.current.get(applicationId);
    if (!session) {
      session = new ApplicationReviewSession(
        (attempt) => withOwner((ownerClient) => markBrandApplicationUnderReview(ownerClient, attempt)),
        () => withOwner((ownerClient) => loadBrandApplicationState(ownerClient, applicationId, campaignId,
          applicant.campaign_version)),
      );
      reviewSessions.current.set(applicationId, session);
    }
    return session;
  }

  function markApplicantBusy(applicationId: string, busy: boolean) {
    setBusyApplicants((current) => {
      const next = new Set(current);
      if (busy) next.add(applicationId);
      else next.delete(applicationId);
      return next;
    });
  }

  function focusDecisionOutcome(outcome: "accepted" | "passed") {
    requestAnimationFrame(() => {
      const nextStep = outcome === "accepted"
        ? acceptedOutcomeRef.current?.querySelector<HTMLElement>("a")
          ?? acceptedOutcomeRef.current
        : applicationStateRef.current;
      nextStep?.focus();
    });
  }

  async function sendReviewUpdate(retryPending: boolean) {
    const applicant = selected;
    if (!currentOwner || !applicant || acceptUncertain || passUncertain || decisionRefreshRequired
        || (!retryPending && applicant.application_state !== "submitted")
        || decisionInFlight.current.has(applicant.application_id)) return;
    decisionInFlight.current.add(applicant.application_id);
    const currentOwnerGeneration = ownerGeneration.current;
    markApplicantBusy(applicant.application_id, true);
    const session = reviewSessionFor(applicant);
    setReviewError(null);
    try {
      if (retryPending) await session.retryPending();
      else await session.markUnderReview(applicant.application_id, workspaceId,
        applicant.campaign_version);
      if (currentOwnerGeneration !== ownerGeneration.current) return;

      // An exact receipt confirms the original update. A later decision can
      // already be current by the time the receipt arrives.
      const listGeneration = generation.current;
      const currentState = await withOwner((ownerClient) => loadBrandApplicationState(
        ownerClient, applicant.application_id, campaignId, applicant.campaign_version,
      )).catch((cause: unknown) => {
        if (cause instanceof OwnerSessionMismatchError || isBrandApplicantAccessError(cause)) throw cause;
        return null;
      });
      if (currentOwnerGeneration !== ownerGeneration.current) return;
      const stillSelected = activeApplicantId.current === applicant.application_id;
      if (stillSelected) {
        setReviewUncertain(false);
        setReviewError(null);
      }
      if (!currentState || currentState === "submitted" || generation.current !== listGeneration) {
        if (stillSelected) setDecisionRefreshRequired(true);
        setRetry((value) => value + 1);
        return;
      }
      setApplicants((rows) => applyApplicantStateToList(
        rows, applicant.application_id, currentState, filter,
      ));
      setSelected((current) => current?.application_id === applicant.application_id
        ? { ...current, application_state: currentState } : current);
    } catch (cause) {
      if (currentOwnerGeneration !== ownerGeneration.current) return;
      if (cause instanceof OwnerSessionMismatchError || isBrandApplicantAccessError(cause)) {
        clearApplicantAccess();
        return;
      }
      const uncertain = session.hasPendingResult;
      const stale = typeof cause === "object" && cause !== null && "code" in cause
        && cause.code === "P0001";
      if (stale) setRetry((value) => value + 1);
      if (activeApplicantId.current === applicant.application_id && stale) {
        setDecisionRefreshRequired(true);
        setReviewError(null);
      } else if (activeApplicantId.current === applicant.application_id) {
        setReviewUncertain(uncertain);
        setReviewError(uncertain
          ? "The status update may have saved. Retry it to confirm."
          : "The status could not be updated. Refresh the list and try again.");
      }
    } finally {
      if (currentOwnerGeneration === ownerGeneration.current) {
        decisionInFlight.current.delete(applicant.application_id);
        markApplicantBusy(applicant.application_id, false);
      }
    }
  }

  async function sendPass(retryPending: boolean) {
    const applicant = selected;
    if (!currentOwner || !applicant || acceptUncertain || reviewUncertain || decisionRefreshRequired
        || (!retryPending && !["submitted", "under_review"].includes(applicant.application_state))
        || decisionInFlight.current.has(applicant.application_id)) return;
    decisionInFlight.current.add(applicant.application_id);
    const currentOwnerGeneration = ownerGeneration.current;
    markApplicantBusy(applicant.application_id, true);
    const session = passSessionFor(applicant);
    setPassError(null);
    try {
      if (retryPending) await session.retryPending();
      else await session.pass(applicant.application_id,
        applicant.application_state as "submitted" | "under_review");
      if (currentOwnerGeneration !== ownerGeneration.current) return;
      setApplicants((rows) => applyApplicantStateToList(
        rows, applicant.application_id, "passed", filter,
      ));
      setSelected((current) => current?.application_id === applicant.application_id
        ? { ...current, application_state: "passed" } : current);
      focusDecisionOutcome("passed");
      setPassConfirm(false);
      setPassUncertain(false);
    } catch (cause) {
      if (currentOwnerGeneration !== ownerGeneration.current) return;
      if (cause instanceof OwnerSessionMismatchError || isBrandApplicantAccessError(cause)) {
        clearApplicantAccess();
        return;
      }
      const uncertain = session.hasPendingResult;
      const stale = typeof cause === "object" && cause !== null && "code" in cause
        && cause.code === "P0001";
      if (stale) setRetry((value) => value + 1);
      if (activeApplicantId.current === applicant.application_id && stale) {
        setDecisionRefreshRequired(true);
        setPassError(null);
      } else if (activeApplicantId.current === applicant.application_id) {
        setPassUncertain(uncertain);
        setPassError(uncertain
          ? "The decision may have saved. Retry the original decision to confirm it."
          : "The decision could not be saved. Refresh the list and try again.");
      }
    } finally {
      if (currentOwnerGeneration === ownerGeneration.current) {
        decisionInFlight.current.delete(applicant.application_id);
        markApplicantBusy(applicant.application_id, false);
      }
    }
  }

  async function sendAccept(retryPending: boolean) {
    const applicant = selected;
    if (!currentOwner || !applicant || passUncertain || reviewUncertain || decisionRefreshRequired
        || (!retryPending && (!canAcceptSelected
          || !["submitted", "under_review"].includes(applicant.application_state)))
        || decisionInFlight.current.has(applicant.application_id)) return;
    decisionInFlight.current.add(applicant.application_id);
    const currentOwnerGeneration = ownerGeneration.current;
    markApplicantBusy(applicant.application_id, true);
    const session = acceptSessionFor(applicant);
    setAcceptError(null);
    try {
      const dealId = retryPending
        ? await session.retryPending()
        : await session.accept(applicant.application_id,
          applicant.application_state as "submitted" | "under_review");
      if (currentOwnerGeneration !== ownerGeneration.current) return;
      if (!acceptedAnalyticsTracked.current.has(applicant.application_id)) {
        acceptedAnalyticsTracked.current.add(applicant.application_id);
        productAnalytics?.track("campaign_application_accepted");
      }
      setAcceptedDealIds((current) => ({ ...current, [applicant.application_id]: dealId }));
      setApplicants((rows) => applyApplicantStateToList(
        rows, applicant.application_id, "accepted", filter,
      ));
      setSelected((current) => current?.application_id === applicant.application_id
        ? { ...current, application_state: "accepted" } : current);
      focusDecisionOutcome("accepted");
      setAcceptConfirm(false);
      setAcceptUncertain(false);
    } catch (cause) {
      if (currentOwnerGeneration !== ownerGeneration.current) return;
      if (cause instanceof OwnerSessionMismatchError || isBrandApplicantAccessError(cause)) {
        clearApplicantAccess();
        return;
      }
      const uncertain = session.hasPendingResult;
      const code = typeof cause === "object" && cause !== null && "code" in cause
        && typeof cause.code === "string" ? cause.code : null;
      const stale = code === "P0001";
      if (stale || code === "55000") setRetry((value) => value + 1);
      if (activeApplicantId.current === applicant.application_id && stale) {
        setDecisionRefreshRequired(true);
        setAcceptError(null);
      } else if (activeApplicantId.current === applicant.application_id) {
        setAcceptUncertain(uncertain);
        setAcceptError(uncertain
          ? "The decision may have saved. Retry the original decision to confirm its deal."
          : code === "55000"
            ? "The campaign is closed or at its Creator limit. The applicant list is refreshing."
            : "The decision could not be saved. Refresh the list and try again.");
      }
    } finally {
      if (currentOwnerGeneration === ownerGeneration.current) {
        decisionInFlight.current.delete(applicant.application_id);
        markApplicantBusy(applicant.application_id, false);
      }
    }
  }

  const campaignRoot = `/brand/campaigns/${encodeURIComponent(campaignId)}`;
  const workspaceQuery = `?workspace=${encodeURIComponent(workspaceId)}`;
  return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-applicants brand-applicants--${appearance}`
    + (initialSelected ? " brand-applicants--detail-route" : "") + ` ${styles.theme}`}>
    <a className="skip-link" href="#main-content">Skip to main content</a>
    <main className="brand-applicants__main" id="main-content" tabIndex={-1}>
      <section className={styles.campaignHeroBand} aria-labelledby="campaign-title">
        <div className={styles.campaignHero}>
          <div className={styles.campaignHeroCopy}>
            <span className={styles.brandEyebrow}>{brandName}</span>
            <h1 id="campaign-title">Applicants</h1>
            <Link className={styles.campaignListLink} href={`/brand/campaigns${workspaceQuery}`}>
              <span aria-hidden="true">‹</span> All campaigns
            </Link>
          </div>
          <article className={styles.activeCampaign} aria-labelledby="applicant-campaign-title">
            <div className={styles.activeCampaignHeading}>
              <span>Brief v{campaignVersion}</span>
              <span className={styles.campaignStatus} data-open={campaignStatus === "Accepting applications"}>
                <i aria-hidden="true" />{campaignStatus}
              </span>
            </div>
            <h2 id="applicant-campaign-title">{campaignTitle}</h2>
            <div className={`${styles.activeCampaignBody}${campaignImageUrl ? ` ${styles.activeCampaignBodyWithImage}` : ""}`}>
              {campaignImageUrl && <img src={campaignImageUrl} alt="Campaign product" />}
              <div className={styles.activeCampaignSummary}>
                {campaignDeliverablesSummary && <p>{campaignDeliverablesSummary}</p>}
                <span className={styles.campaignKind}>{kinds[campaignKind]}</span>
              </div>
              {currentOwner && !listAccessDenied && (campaignCompensation !== null || campaignApplicantCount != null) && <dl>
                {campaignCompensation && <div><dt>Compensation</dt><dd>{campaignCompensation}</dd></div>}
                {campaignApplicantCount !== null && campaignApplicantCount !== undefined &&
                  <div><dt>Applications to this brief</dt><dd>{campaignApplicantCount}</dd></div>}
              </dl>}
            </div>
          </article>
        </div>
      </section>
      <div className={styles.campaignWorkspace}>
        <BrandCampaignNavigation className={styles.campaignTabs} current="applicants"
          overviewHref={`${campaignRoot}${workspaceQuery}`} applicantsHref={`${campaignRoot}/applicants${workspaceQuery}`}
          inboxHref={ready.Inbox ? `/brand/inbox${workspaceQuery}` : undefined} />
      {ownerSessionState === "checking" && <p className="brand-applicants__message" role="status" aria-live="polite">
        Checking access to this campaign…
      </p>}
      {ownerSessionState === "unavailable" && <div className="brand-applicants__message" role="alert">
        Sign in with a Brand account that can review this campaign.
      </div>}
      {currentOwner && status === "loading" && <p className="brand-applicants__message" role="status" aria-live="polite">
        {canShowApplicants ? "Refreshing applicants…" : "Loading applicants…"}
      </p>}
      {currentOwner && status === "error" && <div className="brand-applicants__message" role="alert">
        <p>{listAccessDenied
          ? "Access to this campaign’s applicants is no longer available."
          : canShowApplicants
          ? "Could not refresh the list. Showing the last loaded results."
          : "Applicants could not load."}</p>
        {!canShowApplicants && <button type="button" onClick={refreshApplicants}>Retry loading applicants</button>}
      </div>}
        {currentOwner && <div className={styles.reviewGrid}>
          <aside className={styles.reviewQueue} aria-label="Application queue">
            <div className={styles.queueToolbar}>
              <label className={styles.visuallyHidden} htmlFor="application-status-filter">Filter applications</label>
              <select id="application-status-filter" value={filter}
                disabled={!currentOwner} onChange={(event) => setFilter(event.target.value as ApplicantFilter)}>
                {filters.map((option) => <option key={option.value} value={option.value}>{option.label}</option>)}
              </select>
              <span className={styles.queueSort} aria-label="Sorted newest first">Newest</span>
              <button type="button" aria-label={status === "error" ? "Retry applicant list refresh" : "Refresh applicant list"}
                disabled={status === "loading" || status === "more"} onClick={refreshApplicants}>
                {status === "loading" ? "Refreshing…" : status === "error" ? "Retry" : "Refresh"}
              </button>
            </div>
            <form className="brand-applicants__search" role="search" onSubmit={(event) => {
              event.preventDefault();
              if (!currentOwner) return;
              setSearch(query.trim());
            }}>
              <label htmlFor="applicant-search">Search creators</label>
              <div><input ref={searchInputRef} id="applicant-search" type="search" maxLength={80}
                aria-describedby={searchNotApplied ? "applicant-search-pending" : undefined}
                disabled={!currentOwner} value={query} onChange={(event) => setQuery(event.target.value)}
                placeholder="Name or handle" />
                <button type="submit" disabled={!currentOwner}>Search</button>
                {hasControlsToReset && <button type="button" className={styles.clearSearch}
                  aria-label="Clear search and status filters" disabled={!currentOwner}
                  onClick={clearSearchAndFilters}>Clear</button>}
              </div>
              {searchNotApplied && <p id="applicant-search-pending" className={styles.searchStatus}>
                Search to apply changes.
              </p>}
            </form>
            <div className={styles.reviewQueueList}>
              {canShowApplicants && applicants.map((applicant) => <button type="button"
                key={applicant.application_id}
                className={styles.reviewQueueItem}
                aria-pressed={applicant.application_id === selected?.application_id}
                onClick={() => openApplicant(applicant)}>
                <span className={styles.reviewQueueAvatar} aria-hidden="true">
                  {queueAvatars[applicant.application_id]
                    ? <img src={queueAvatars[applicant.application_id]} alt="" />
                    : (applicant.creator_display_name || "C").charAt(0).toUpperCase()}
                </span>
                <span className={styles.reviewQueueIdentity}>
                  <span className={styles.reviewQueueName}>
                    {applicant.creator_display_name || "Creator profile unavailable"}
                  </span>
                  <span className={styles.reviewQueueAge}>{applicationAge(applicant.submitted_at)}</span>
                <span className={styles.reviewQueueAge}>Brief v{applicant.campaign_version}</span>
                </span>
                <span className={styles.reviewQueueState}
                  data-state={applicant.application_state}>
                  {states[applicant.application_state]}
                </span>
              </button>)}
            </div>
            {status === "error" && canShowApplicants && <p className={styles.moreError} role="alert">
              The list could not refresh. Showing the last results.
            </p>}
            {cursor && status === "more_error" && <p id="applicant-more-error" className={styles.moreError} role="alert">
              More applications could not load. Your current results are unchanged.
            </p>}
            {cursor && <button className={styles.reviewQueueMore} type="button"
              aria-live="polite" aria-busy={status === "more"}
              aria-describedby={status === "more_error" ? "applicant-more-error" : undefined}
              disabled={status === "more" || status === "loading"} onClick={() => void loadMore()}>
              {status === "more" ? "Loading applicants…" : status === "more_error"
                ? "Retry loading applications" : "Load more applications"}
            </button>}
          </aside>
          <section className={styles.reviewCreator} aria-label="Selected application">
            {selected && (canShowApplicants || selected.application_id === initialSelected?.application_id) ? <>
            {selectedRefreshFailed && <p className={styles.actionStatus} role="status" aria-live="polite">
              Could not refresh this application. Showing the last confirmed details.
            </p>}
            <div className={styles.applicantReviewHeading}>
              <div className="brand-applicants__identity">
                {avatar ? <img src={avatar} alt="" />
                  : <div className="brand-applicants__monogram" aria-hidden="true">
                    {(selected.creator_display_name || "C").charAt(0).toUpperCase()}</div>}
                <div><h2 id="selected-applicant-title">
                  {selected.creator_display_name || "Creator profile unavailable"}</h2>
                  {selected.creator_handle && <p>@{selected.creator_handle}</p>}
                </div>
              </div>
              <p ref={applicationStateRef} tabIndex={-1} id="selected-applicant-state" role="status" aria-live="polite" aria-atomic="true"
                className={`brand-applicants__state brand-applicants__status--${selected.application_state}`}>
                {states[selected.application_state]}
              </p>
            </div>
            <div className={styles.reviewTabs} role="group" aria-label="Application details">
              <button type="button" aria-pressed={selectedPanel === "application"}
                onClick={() => setSelectedPanel("application")}>Application</button>
              <button type="button" aria-pressed={selectedPanel === "profile"}
                onClick={() => setSelectedPanel("profile")}>Creator profile</button>
            </div>
            {selectedPanel === "application" ? <div className={styles.applicationContent}>
              {selected.pitch && <section className="brand-applicants__section">
                <h3>Creator’s message</h3>
                <p>{selected.pitch}</p>
              </section>}
              {selected.creator_work_example_urls?.length ? <section className="brand-applicants__section">
                <h3>Work examples</h3>
                <ul className="brand-applicants__work">
                  {selected.creator_work_example_urls.map((value, index) => {
                    const url = safeWorkUrl(value);
                    return url && <li key={`${url}-${index}`}><a href={url} target="_blank" rel="noopener noreferrer">
                      Work example {index + 1}<span aria-hidden="true">↗</span></a></li>;
                  })}
                </ul>
              </section> : null}
              {!selected.pitch && !selected.creator_work_example_urls?.length &&
                <p className={styles.emptyApplication}>No message or work examples.</p>}
            </div> : <div className={styles.profileContent}>
              {(selected.creator_bio || selected.creator_experience || selected.creator_signature?.length) &&
                <section className="brand-applicants__section">
                  {selected.creator_bio && <p>{selected.creator_bio}</p>}
                  {selected.creator_experience && <p className="brand-applicants__detail-line">
                    <strong>Experience</strong>{selected.creator_experience}</p>}
                  {selected.creator_signature?.length ? <div className="brand-applicants__chips">
                    {selected.creator_signature.map((item) => <span key={item}>{item}</span>)}
                  </div> : null}
                </section>}
              <AccountEvidence applicant={selected} />
            </div>}
            </> : <div className={styles.emptyColumn} role="status">
              <h2>{status === "loading" ? "Loading applications" : canShowApplicants
                && applicants.length === 0 && !hasSearchOrFilter
                ? "No applications yet" : canShowApplicants && applicants.length === 0
                  ? "No matching applications" : "Select an application"}</h2>
              {canShowApplicants && applicants.length === 0 && <p>
                {hasSearchOrFilter ? "Change the search or status filter." : "New applications will appear here."}
              </p>}
              {canShowApplicants && applicants.length > 0 && !selected &&
                <p>Choose an application to review.</p>}
            </div>}
          </section>
          <aside className={styles.reviewBrief} aria-label="Application details and decision">
            {selected && (canShowApplicants || selected.application_id === initialSelected?.application_id) ? <>
            <h2 className={styles.applicationDetailsHeading}>Application details</h2>
            <dl className={styles.applicationDetails}>
              <div><dt>Deliverables</dt><dd>{selectedBrief?.deliverables_summary ||
                (headingMatchesSelection ? campaignDeliverablesSummary : null) || "—"}</dd></div>
              {selectedCompensation && <div><dt>Compensation</dt><dd>{selectedCompensation}</dd></div>}
              <div><dt>Campaign type</dt><dd>{kinds[selectedBrief?.kind ?? campaignKind]}</dd></div>
              <div><dt>Deadline</dt><dd>{selectedBrief?.due_at && Number.isFinite(Date.parse(selectedBrief.due_at))
                ? new Date(selectedBrief.due_at).toLocaleDateString(undefined, { month: "short", day: "numeric", year: "numeric" })
                : "Not set"}</dd></div>
              <div><dt>Status</dt><dd><span className={styles.applicationStatusValue}
                data-state={selected.application_state}>{states[selected.application_state]}</span></dd></div>
            </dl>
            {briefStatus === "loading" && <section className="brand-applicants__brief-loading"
              role="status" aria-live="polite">Loading brief version {selected.campaign_version}…</section>}
            {briefStatus === "error" && <section className="brand-applicants__brief-loading" role="alert">
              <p>Brief version {selected.campaign_version} could not load.</p>
              <button type="button" onClick={() => setBriefRetry((value) => value + 1)}>Retry brief</button>
            </section>}
            {briefStatus === "ready" && brief?.campaign_id === campaignId
              && brief.campaign_version === selected.campaign_version && <details className={styles.fullBrief}>
                <summary>Campaign brief · v{selected.campaign_version}</summary>
                <ApplicantBrief brief={brief} />
              </details>}
            {showDecision && <div className="brand-applicants__decision" aria-busy={actionBusy}>
          {actionBusy && <p className={styles.actionStatus} role="status" aria-live="polite">
            {acceptUncertain || passUncertain || reviewUncertain
              ? "Checking the original update…" : "Saving decision…"}
          </p>}
          {decisionRefreshRequired ? <div className={styles.decisionRefresh} role="alert">
            <p>{selectedRefreshFailed || status === "error"
              ? "Refresh the applicant list to confirm the current status before deciding."
              : "Checking the current application status…"}</p>
          </div> : <>
          {selected.application_state === "accepted" && <div ref={acceptedOutcomeRef} tabIndex={-1}
            className="brand-applicants__accepted" role="status">
            <p className="brand-applicants__draft-note">
              Accepted. The deal is ready; its commercial terms remain an unsent draft.
            </p>
            {acceptedDealIds[selected.application_id] && ready.Contracts && <a
              className="brand-applicants__agreement-link"
              href={`/brand/contracts?workspace=${encodeURIComponent(workspaceId)}&deal=${encodeURIComponent(acceptedDealIds[selected.application_id])}`}>
              Prepare agreement
            </a>}
            {acceptedDealIds[selected.application_id] && ready.Inbox && <a className="brand-applicants__conversation-link"
              href={`/brand/inbox/${encodeURIComponent(acceptedDealIds[selected.application_id])}?workspace=${encodeURIComponent(workspaceId)}`}>
              Open private conversation
            </a>}
            {!acceptedDealIds[selected.application_id] && ready.Inbox && conversationLookup === "loading" &&
              <p className="brand-applicants__conversation-status" aria-live="polite">Loading conversation…</p>}
            {!acceptedDealIds[selected.application_id] && ready.Inbox && conversationLookup === "missing" &&
              <p className="brand-applicants__conversation-status">The conversation is unavailable for this application.</p>}
            {!acceptedDealIds[selected.application_id] && ready.Inbox && conversationLookup === "error" &&
              <button type="button" className="brand-applicants__conversation-retry"
                onClick={() => setConversationRetry((value) => value + 1)}>Try again</button>}
          </div>}
          {acceptError && <p className="brand-applicants__decision-error" role="alert">{acceptError}</p>}
          {reviewError && <p className="brand-applicants__decision-error" role="alert">{reviewError}</p>}
          {reviewUncertain ? <button type="button" className={styles.reviewAction}
            disabled={actionBusy} onClick={() => void sendReviewUpdate(true)}>
            {actionBusy ? "Checking…" : "Retry original review update"}
          </button> : !acceptUncertain && !passUncertain
              && selected.application_state === "submitted" && <button type="button"
                className={styles.reviewAction} disabled={actionBusy}
                onClick={() => void sendReviewUpdate(false)}>Mark under review</button>}
          {!canAcceptSelected && !acceptUncertain && briefStatus !== "error"
            && ["submitted", "under_review"].includes(selected.application_state) &&
            <p className={styles.actionStatus} role="status" aria-live="polite">
              Load this application’s brief before accepting.
            </p>}
          {acceptUncertain ? <button type="button" className="brand-applicants__accept-action" disabled={actionBusy}
            onClick={() => void sendAccept(true)}>
            {actionBusy ? "Checking…" : "Retry original Accept decision"}
          </button> : !passUncertain && !reviewUncertain
              && ["submitted", "under_review"].includes(selected.application_state) && (
            acceptConfirm ? <div className="brand-applicants__confirm brand-applicants__confirm--accept"
              role="group" aria-label="Confirm acceptance">
              <p>Accepting creates a shared deal with brief v{selected.campaign_version}. Terms stay an unsent draft; no payment is made.</p>
              <button type="button" className="brand-applicants__keep-reviewing" disabled={actionBusy} onClick={() => setAcceptConfirm(false)}>
                Keep reviewing</button>
              <button type="button" className="brand-applicants__accept-action" disabled={actionBusy || !canAcceptSelected} onClick={() => void sendAccept(false)}>
                {actionBusy ? "Saving…" : "Confirm acceptance"}</button>
            </div> : <button type="button" className="brand-applicants__accept-action" disabled={actionBusy || !canAcceptSelected}
              onClick={() => { setPassConfirm(false); setAcceptConfirm(true); }}>
              Accept application</button>
          )}
          {passError && <p className="brand-applicants__decision-error" role="alert">{passError}</p>}
          {passUncertain ? <button type="button" className="brand-applicants__pass-action" disabled={actionBusy}
            onClick={() => void sendPass(true)}>
            {actionBusy ? "Checking…" : "Retry original Pass decision"}
          </button> : !acceptUncertain && !reviewUncertain
              && ["submitted", "under_review"].includes(selected.application_state) && (
            passConfirm ? <div className="brand-applicants__confirm brand-applicants__confirm--pass"
              role="group" aria-label="Confirm passing on this application">
              <p>Pass on this application? It will leave your review queue.</p>
              <button type="button" className="brand-applicants__keep-reviewing" disabled={actionBusy} onClick={() => setPassConfirm(false)}>
                Keep reviewing</button>
              <button type="button" className="brand-applicants__pass-action" disabled={actionBusy} onClick={() => void sendPass(false)}>
                {actionBusy ? "Saving…" : "Confirm pass"}</button>
            </div> : <button type="button" className="brand-applicants__pass-action" disabled={actionBusy}
              onClick={() => { setAcceptConfirm(false); setPassConfirm(true); }}>
              Pass on application</button>
          )}
          </>}
            </div>}
            </> : <div className={styles.emptyColumn}>
              <h2>Campaign brief</h2>
              <p>Select an application to compare its version with the live brief and review the decision options.</p>
            </div>}
          </aside>
        </div>}
      </div>
    </main>
    <DeskNavigation role="brand" current="Campaigns" ready={ready}
      workspaceId={workspaceId} identityName={brandName} />
  </div>;
}
