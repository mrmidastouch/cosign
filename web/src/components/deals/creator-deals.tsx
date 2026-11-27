"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { NotificationEntryLink } from "@/components/notification-entry-link";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { CreatorDealBriefTerms } from "@/components/deals/creator-deal-brief-terms";
import { creatorDealBriefTerms } from "@/lib/creator-deal-brief-terms";
import { oldestDealCursor, refreshDealPages } from "@/lib/deal-page-refresh";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  getCreatorDealWorkspace, getCreatorDealWorkspaceMedia,
  type CreatorDealWorkspace, type CreatorDealWorkspaceMedia,
} from "@/lib/supabase/creator-deal-workspace";
import styles from "./creator-deals.module.css";
import { presentDealPaymentStage } from "@/lib/payments/deal-stage";
import {
  getDealPaymentPreflight, type DealPaymentPreflight,
} from "@/lib/supabase/deal-payments";
import {
  isRespondableCreatorOutreachState, listCreatorDealPage,
  respondToCreatorOutreachOffer, signDealBrandAvatar,
  type CreatorDealCard, type CreatorDealCursor, type CreatorDealStage,
  type CreatorOutreachAction, type CreatorOutreachResponseAttempt,
} from "@/lib/supabase/creator-deals";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";
import { creatorDealsSessionMatchesOwner, normalizeCreatorDealsOwnerId } from "@/lib/creator-deals-owner";

type DealWithAvatar = CreatorDealCard & { avatarUrl: string | null };
type LoadState = "loading" | "ready" | "error" | "more" | "more_error";
type ResponseAttempts = Record<string, CreatorOutreachResponseAttempt>;
type PaymentStatusSnapshot =
  | { state: "loading" }
  | { state: "error" }
  | { state: "ready"; details: DealPaymentPreflight };
type PaymentStatusByDeal = Record<string, PaymentStatusSnapshot>;

const responseStoragePrefix = "cosign.creator-outreach-response.v1";
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const paymentStatusStages = new Set<CreatorDealStage>([
  "approved", "payment_due", "payment_in_progress", "completed",
]);

const kindLabel = {
  tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads",
};
const stageLabel: Record<CreatorDealStage, string> = {
  accepted_or_outreach: "Accepted",
  contract_pending: "Contract being prepared",
  signed_pre_start: "Signed · Before start",
  in_progress: "In progress",
  creator_marked_complete: "Completion submitted",
  brand_dispute: "Completion under review",
  approved: "Completion approved",
  payment_due: presentDealPaymentStage("payment_due").label,
  payment_in_progress: presentDealPaymentStage("payment_in_progress").label,
  completed: "Deal completed",
  read_only_archive: "Archived",
};

function stageGuidance(stage: CreatorDealStage): string | null {
  switch (stage) {
    case "accepted_or_outreach":
      return "Check agreement status in the deal workspace. Work starts after signing.";
    case "contract_pending":
      return "The Brand is preparing the agreement.";
    case "signed_pre_start":
      return "Work starts when the campaign opens.";
    case "in_progress":
      return "Review the brief and submit deliverables in the workroom.";
    case "creator_marked_complete":
      return "Your completion is with the Brand for review.";
    case "brand_dispute":
      return "The Brand is reviewing your completion. Check the deal workspace for updates.";
    case "approved":
      return "The Brand approved your completion. Cosign can’t track the payment terms in this agreement.";
    case "payment_due":
      return "A payment obligation is recorded from the signed agreement. This status does not confirm a transfer.";
    case "payment_in_progress":
      return presentDealPaymentStage(stage).creatorDetail;
    case "completed":
      return "The deal is marked complete. Open the workspace for any provider-confirmed payment status.";
    case "read_only_archive":
      return null;
  }
}

function paymentStatusCopy(stage: CreatorDealStage, details: DealPaymentPreflight): string {
  if (details.obligation_id) {
    switch (details.funding_status) {
      case "received": return "Funds received · verified by provider";
      case "cleared": return "Funds cleared · verified by provider";
      case "returned": return "Funds returned · verified by provider";
      case "not_received":
        if (details.submission_status === "brand_reported_sent") {
          return "Historical Brand transfer report. Receipt is not verified.";
        }
        if (details.submission_status === "brand_reported_cancelled") {
          return "The Brand withdrew a historical transfer report. Receipt is not verified.";
        }
        if (stage === "approved" || stage === "payment_due") return "Cosign checkout isn’t available yet. Don’t arrange payment outside Cosign.";
        if (stage === "completed") return "No provider-confirmed receipt is recorded.";
        return "No Cosign payment receipt is recorded.";
      default: return "Payment status is unavailable.";
    }
  }

  if (details.reason_code === "unsupported_contract_payment_terms") {
    return "Cosign can’t track the payment schedule in the signed agreement.";
  }
  if (details.reason_code === "signed_contract_required") {
    return "A signed agreement is required before payment tracking can start.";
  }
  if (stage === "approved" && details.reason_code === "deal_not_payment_due") return "Payment isn’t due yet.";
  if (details.can_create_obligation || details.reason_code === "brand_action_required") {
    if (stage === "approved") return "The Brand must record the signed obligation before tracking can start.";
    if (stage === "payment_due") {
      return "The Brand must record the signed obligation before payment can be tracked.";
    }
  }
  if (stage === "payment_due") return "Payment due. The signed obligation hasn’t been recorded.";
  if (stage === "completed") return "Provider-confirmed receipt is unavailable.";
  return "Payment tracking hasn’t started.";
}

function paymentStatusMessage(
  stage: CreatorDealStage,
  snapshot: PaymentStatusSnapshot | undefined,
): string | null {
  if (!paymentStatusStages.has(stage)) return null;
  if (!snapshot || snapshot.state === "loading") return "Checking payment status…";
  if (snapshot.state === "error") return "Payment status unavailable. Refresh to try again.";
  return paymentStatusCopy(stage, snapshot.details);
}

function pendingPaymentStatuses(deals: readonly CreatorDealCard[]): PaymentStatusByDeal {
  const statuses: PaymentStatusByDeal = {};
  for (const deal of deals) {
    if (paymentStatusStages.has(deal.deal_stage)) {
      statuses[deal.deal_id.toLowerCase()] = { state: "loading" };
    }
  }
  return statuses;
}

function dealActionLabel(stage: CreatorDealStage): string {
  switch (stage) {
    case "in_progress": return "Open workroom";
    case "creator_marked_complete":
    case "brand_dispute":
    case "payment_due":
    case "payment_in_progress": return "View status";
    case "completed": return "View completed deal";
    case "read_only_archive": return "View archive";
    default: return "View deal";
  }
}

function isClosedDeal(stage: CreatorDealStage): boolean {
  return stage === "completed" || stage === "read_only_archive";
}

function readResponseAttempts(storageKey: string): ResponseAttempts {
  try {
    const raw = window.sessionStorage.getItem(storageKey);
    if (!raw) return {};
    const saved: unknown = JSON.parse(raw);
    if (!Array.isArray(saved)) return {};
    const attempts: ResponseAttempts = {};
    for (const item of saved) {
      if (!item || typeof item !== "object") continue;
      const attempt = item as CreatorOutreachResponseAttempt;
      if (!uuid.test(attempt.dealId) || !uuid.test(attempt.requestId)
          || !isRespondableCreatorOutreachState(attempt.expectedState)
          || (attempt.action !== "accept" && attempt.action !== "decline")) continue;
      attempts[attempt.dealId.toLowerCase()] = {
        ...attempt,
        dealId: attempt.dealId.toLowerCase(),
        requestId: attempt.requestId.toLowerCase(),
      };
    }
    return attempts;
  } catch { return {}; }
}

function responseStatus(deal: CreatorDealCard) {
  if (deal.deal_origin !== "brand_outreach" || !deal.creator_response) return null;
  if (deal.deal_stage === "read_only_archive" && deal.outreach_offer_state === "withdrawn_pre_start"
      && (deal.creator_response === "pending" || deal.creator_response === "accepted")) return "withdrawn";
  // The RPC projects elapsed deadlines with database time; keep client clocks out of this state.
  return deal.creator_response;
}

function responseLabel(deal: CreatorDealCard, response: ReturnType<typeof responseStatus>): string | null {
  if (response === "pending") {
    return isRespondableCreatorOutreachState(deal.outreach_offer_state)
      ? "Offer pending" : "Offer closed";
  }
  switch (response) {
    case "withdrawn": return "Withdrawn by Brand";
    case "accepted": return "Offer accepted";
    case "declined": return "Offer declined";
    case "expired": return "Offer expired";
    default: return null;
  }
}

type OutreachBriefState =
  | { status: "loading" }
  | { status: "missing" }
  | { status: "error"; message: string }
  | { status: "ready"; workspace: CreatorDealWorkspace; media: CreatorDealWorkspaceMedia };

function safeBriefUrl(value: string | null): string | null {
  if (!value) return null;
  try {
    const url = new URL(value);
    return url.protocol === "https:" ? url.toString() : null;
  } catch { return null; }
}

function CreatorOutreachBriefReview({ deal, client }: {
  deal: CreatorDealCard;
  client: ReturnType<typeof createBrowserSupabaseClient>;
}) {
  const [state, setState] = useState<OutreachBriefState>({ status: "loading" });
  const [retry, setRetry] = useState(0);

  useEffect(() => {
    let active = true;
    setState({ status: "loading" });
    getCreatorDealWorkspace(client, deal.deal_id).then(async (workspace) => {
      if (!active) return;
      if (!workspace) {
        setState({ status: "missing" });
        return;
      }
      const matchesSavedOffer = workspace.deal_id.toLowerCase() === deal.deal_id.toLowerCase()
        && workspace.campaign_id.toLowerCase() === deal.campaign_id.toLowerCase()
        && workspace.campaign_version === deal.campaign_version
        && workspace.deal_origin === "brand_outreach"
        && workspace.brand_profile_id.toLowerCase() === deal.brand_profile_id.toLowerCase();
      if (!matchesSavedOffer) {
        setState({ status: "error", message: "This saved offer no longer matches its published brief. Refresh My deals and try again." });
        return;
      }
      const media = await getCreatorDealWorkspaceMedia(client, workspace);
      if (active) setState({ status: "ready", workspace, media });
    }).catch(() => {
      if (active) setState({ status: "error", message: "The published brief couldn’t load." });
    });
    return () => { active = false; };
  }, [client, deal.deal_id, deal.campaign_id, deal.campaign_version,
    deal.brand_profile_id, retry]);

  if (state.status === "loading") return <div className={styles.outreachBriefState} role="status">
    Loading the published brief…
  </div>;
  if (state.status === "missing") return <div className={styles.outreachBriefState} role="status">
    This offer’s published brief isn’t available.
  </div>;
  if (state.status === "error") return <div className={styles.outreachBriefState} role="alert">
    <p>{state.message}</p>
    <button type="button" className={styles.responseRefresh}
      onClick={() => setRetry((value) => value + 1)}>Try again</button>
  </div>;

  const { workspace, media } = state;
  const platformNames = {
    tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
    facebook: "Facebook", youtube: "YouTube",
  };
  return <section className={styles.outreachBrief} aria-label="Published campaign brief">
    <header className={styles.outreachBriefHeader}>
      <div>
        <p className={styles.outreachBriefEyebrow}>Published brief</p>
        <h3>{workspace.title || deal.title || "Campaign"}</h3>
      </div>
      <span>Version {workspace.campaign_version}</span>
    </header>
    {workspace.brief && <p className={styles.outreachBriefIntro}>{workspace.brief}</p>}
    {workspace.deliverables_summary && <div className={styles.outreachBriefField}>
      <h4>Deliverables</h4><p>{workspace.deliverables_summary}</p>
    </div>}
    {workspace.deliverable_items.length > 0 && <div className={styles.outreachBriefField}>
      <h4>Work items</h4>
      <ul>{workspace.deliverable_items.map((item) => <li key={item.id}>
        <strong>{item.title}</strong>{item.instructions && <p>{item.instructions}</p>}
      </li>)}</ul>
    </div>}
    {workspace.requirements && <div className={styles.outreachBriefField}>
      <h4>{workspace.campaign_type === "meta_ads" ? "Campaign goal" : "Requirements"}</h4>
      <p>{workspace.requirements}</p>
    </div>}
    <CreatorDealBriefTerms groups={creatorDealBriefTerms(workspace)} heading="h4"
      className={styles.outreachBriefField} />
    {workspace.rights_summary && <div className={styles.outreachBriefField}>
      <h4>Usage and rights</h4><p>{workspace.rights_summary}</p>
    </div>}
    {workspace.account_requirements && <div className={styles.outreachBriefField}>
      <h4>Account requirements</h4><p>{workspace.account_requirements}</p>
    </div>}
    {workspace.required_two_account_platforms.length > 0 && <div className={styles.outreachBriefField}>
      <h4>Verified accounts</h4>
      <p>Two accounts on {workspace.required_two_account_platforms
        .map((platform) => platformNames[platform]).join(", ")}.</p>
    </div>}
    {workspace.due_at && <p className={styles.outreachBriefDue}>Due {new Intl.DateTimeFormat(undefined,
      { year: "numeric", month: "short", day: "numeric" }).format(new Date(workspace.due_at))}</p>}
    {media.shopImageUrls.length > 0 && <div className={styles.outreachBriefImages}>
      {media.shopImageUrls.map((url, index) => <img key={`${url}-${index}`} src={url}
        alt={`Campaign product ${index + 1}`} />)}
    </div>}
    {workspace.shop_images.length > media.shopImageUrls.length && <p className={styles.outreachBriefDue}>
      Some product images couldn’t load.
    </p>}
    {workspace.examples.length > 0 && <div className={styles.outreachBriefField}>
      <h4>Examples</h4>
      <ul>{workspace.examples.map((example) => {
        const href = safeBriefUrl(example.reference_url);
        return <li key={example.position}>
          {href && <a href={href} target="_blank" rel="noopener noreferrer">
            Open example {example.position}
          </a>}
          {example.note && <p>{example.note}</p>}
        </li>;
      })}</ul>
    </div>}
    {!workspace.brief && !workspace.deliverables_summary && !workspace.deliverable_items.length
      && !workspace.requirements && !workspace.rights_summary && !workspace.account_requirements
      && !workspace.required_two_account_platforms.length && !workspace.due_at
      && !workspace.examples.length && !workspace.shop_images.length &&
      <p className={styles.outreachBriefIntro}>No additional details are attached to this brief.</p>}
  </section>;
}

export function CreatorDeals({ appearance = "system", userId, identityName, chatReady = false, roomReady = false,
  notificationsReady = false, workspaceReady = false, deskReady = false,
  boardReady = false, communityReady = false }: {
  userId: string;
  identityName: string;
  chatReady?: boolean; roomReady?: boolean; notificationsReady?: boolean;
  workspaceReady?: boolean; deskReady?: boolean; boardReady?: boolean;
  communityReady?: boolean; appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const router = useRouter();
  const [deals, setDeals] = useState<DealWithAvatar[]>([]);
  const [paymentStatuses, setPaymentStatuses] = useState<PaymentStatusByDeal>({});
  const [cursor, setCursor] = useState<CreatorDealCursor | null>(null);
  const [state, setState] = useState<LoadState>("loading");
  const [retry, setRetry] = useState(0);
  const [responseAttempts, setResponseAttempts] = useState<ResponseAttempts>({});
  const [responseStorageKey, setResponseStorageKey] = useState<string | null>(null);
  const [responseAttemptsReady, setResponseAttemptsReady] = useState(false);
  const [responseBusyFor, setResponseBusyFor] = useState<string | null>(null);
  const [responseErrors, setResponseErrors] = useState<Record<string, string>>({});
  const [declineConfirmationFor, setDeclineConfirmationFor] = useState<string | null>(null);
  const [now, setNow] = useState<number | null>(null);
  const activeResponses = useRef(new Set<string>());
  const loadedBoundary = useRef<CreatorDealCursor | null>(null);
  const generation = useRef(0);
  const authGeneration = useRef(0);
  const sessionOwnerId = useRef<string | null | undefined>(undefined);
  const [authSessionOwnerId, setAuthSessionOwnerId] = useState<string | null | undefined>(undefined);
  const [authEpoch, setAuthEpoch] = useState(0);
  const normalizedUserId = normalizeCreatorDealsOwnerId(userId)!;
  const authMatchesOwner = authSessionOwnerId === undefined ? null
    : creatorDealsSessionMatchesOwner(authSessionOwnerId, normalizedUserId);

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      const nextOwnerId = normalizeCreatorDealsOwnerId(session?.user.id);
      if (nextOwnerId === sessionOwnerId.current) return;
      sessionOwnerId.current = nextOwnerId;
      // Clear private deal data and fence outstanding reads before React handles
      // the owner update, so a late response cannot restore another account's rows.
      generation.current += 1;
      loadedBoundary.current = null;
      activeResponses.current.clear();
      setAuthEpoch(++authGeneration.current);
      setAuthSessionOwnerId(nextOwnerId);
      setDeals([]);
      setPaymentStatuses({});
      setCursor(null);
      setResponseBusyFor(null);
      setResponseErrors({});
      setDeclineConfirmationFor(null);

      const matchesOwner = creatorDealsSessionMatchesOwner(nextOwnerId, normalizedUserId);
      const storageKey = matchesOwner && nextOwnerId
        ? `${responseStoragePrefix}.${nextOwnerId}` : null;
      setResponseStorageKey(storageKey);
      setResponseAttempts(storageKey ? readResponseAttempts(storageKey) : {});
      setResponseAttemptsReady(true);
      setState(matchesOwner ? "loading" : "error");
    });
    return () => {
      authGeneration.current += 1;
      subscription.unsubscribe();
    };
  }, [client, normalizedUserId]);

  useEffect(() => {
    if (authMatchesOwner !== true) return;
    let active = true;
    let scheduledRefresh: number | null = null;
    let unsubscribe = () => {};

    const scheduleRefresh = () => {
      if (!active || sessionOwnerId.current !== normalizedUserId
          || document.visibilityState !== "visible" || scheduledRefresh !== null) return;
      scheduledRefresh = window.setTimeout(() => {
        scheduledRefresh = null;
        if (active && sessionOwnerId.current === normalizedUserId
            && document.visibilityState === "visible") {
          setRetry((current) => current + 1);
        }
      }, 120);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };

    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibilityChange);
    unsubscribe = subscribeToMyNotificationChanges(
      client, normalizedUserId, scheduleRefresh, scheduleRefresh,
    );

    return () => {
      active = false;
      if (scheduledRefresh !== null) window.clearTimeout(scheduledRefresh);
      unsubscribe();
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [authMatchesOwner, client, normalizedUserId]);

  const loadPaymentStatuses = useCallback(async (
    records: readonly CreatorDealCard[],
  ): Promise<PaymentStatusByDeal> => {
    const statuses: PaymentStatusByDeal = {};
    await Promise.all(records.filter((deal) => paymentStatusStages.has(deal.deal_stage))
      .map(async (deal) => {
        const dealId = deal.deal_id.toLowerCase();
        try {
          statuses[dealId] = {
            state: "ready",
            details: await getDealPaymentPreflight(client, dealId),
          };
        } catch {
          statuses[dealId] = { state: "error" };
        }
      }));
    return statuses;
  }, [client]);

  useEffect(() => {
    if (!responseAttemptsReady || !responseStorageKey) return;
    try {
      const pending = Object.values(responseAttempts);
      if (pending.length) window.sessionStorage.setItem(responseStorageKey, JSON.stringify(pending));
      else window.sessionStorage.removeItem(responseStorageKey);
    } catch { /* The in-memory retry remains available for this page. */ }
  }, [responseAttempts, responseAttemptsReady, responseStorageKey]);

  useEffect(() => {
    setNow(Date.now());
    const timer = window.setInterval(() => setNow(Date.now()), 30_000);
    return () => window.clearInterval(timer);
  }, []);

  useEffect(() => {
    if (authMatchesOwner !== true) {
      setState(authMatchesOwner === null ? "loading" : "error");
      return;
    }
    let active = true;
    const current = ++generation.current;
    const isCurrent = () => active && current === generation.current;
    setState("loading");
    const read = async (before: CreatorDealCursor | null) => {
      const page = await listCreatorDealPage(client, { before });
      return { items: page.deals, nextCursor: page.nextCursor };
    };
    void refreshDealPages(loadedBoundary.current, read, isCurrent).then(async (page) => {
      if (!page || !isCurrent()) return;
      loadedBoundary.current = oldestDealCursor(page.items);
      setDeals(page.items.map((deal) => ({ ...deal, avatarUrl: null })));
      setPaymentStatuses(pendingPaymentStatuses(page.items));
      setCursor(page.nextCursor);
      setState("ready");
      const [urls, nextPaymentStatuses] = await Promise.all([
        Promise.all(page.items.map((deal) => signDealBrandAvatar(client, deal).catch(() => null))),
        loadPaymentStatuses(page.items),
      ]);
      if (isCurrent()) {
        const avatars = new Map(page.items.map((deal, index) => [deal.deal_id.toLowerCase(), urls[index]]));
        // Pagination or a confirmed response can update the list while these
        // secondary reads are still pending. Merge only the decorations.
        setDeals((previous) => previous.map((deal) => avatars.has(deal.deal_id.toLowerCase())
          ? { ...deal, avatarUrl: avatars.get(deal.deal_id.toLowerCase()) ?? null } : deal));
        setPaymentStatuses((previous) => ({ ...previous, ...nextPaymentStatuses }));
      }
    }, () => {
      if (isCurrent()) setState("error");
    });
    return () => { active = false; };
  }, [authEpoch, authMatchesOwner, client, loadPaymentStatuses, retry]);

  useEffect(() => {
    if (deals.length === 0) return;
    const cards = new Map(deals.map((deal) => [deal.deal_id.toLowerCase(), deal]));
    setResponseAttempts((previous) => {
      let changed = false;
      const next = { ...previous };
      for (const [id, attempt] of Object.entries(previous)) {
        const deal = cards.get(id);
        if (!deal) continue;
        const status = responseStatus(deal);
        if (status !== "pending"
            || (deal.outreach_offer_state
              && deal.outreach_offer_state !== attempt.expectedState)) {
          delete next[id];
          changed = true;
        }
      }
      return changed ? next : previous;
    });
  }, [deals, now]);

  async function sendOutreachResponse(deal: CreatorDealCard, action: CreatorOutreachAction) {
    const dealId = deal.deal_id.toLowerCase();
    if (authMatchesOwner !== true || sessionOwnerId.current !== normalizedUserId
        || !responseAttemptsReady || activeResponses.current.size > 0
        || deal.creator_response !== "pending"
        || !isRespondableCreatorOutreachState(deal.outreach_offer_state)) return;
    const saved = responseAttempts[dealId];
    if (saved && (saved.action !== action
        || saved.expectedState !== deal.outreach_offer_state)) return;
    const attempt = saved ?? {
      dealId,
      expectedState: deal.outreach_offer_state,
      action,
      requestId: crypto.randomUUID(),
    };
    const requestOwner = authGeneration.current;
    activeResponses.current.add(dealId);
    if (!saved) setResponseAttempts((previous) => ({ ...previous, [dealId]: attempt }));
    setResponseErrors((previous) => {
      const next = { ...previous };
      delete next[dealId];
      return next;
    });
    setResponseBusyFor(dealId);
    setDeclineConfirmationFor(null);
    try {
      const result = await runWithOwnerAccess(client, normalizedUserId, (ownerClient) =>
        respondToCreatorOutreachOffer(ownerClient, attempt));
      if (requestOwner !== authGeneration.current) return;
      generation.current += 1;
      setResponseAttempts((previous) => {
        const next = { ...previous };
        delete next[dealId];
        return next;
      });
      setDeals((previous) => previous.map((item) => item.deal_id.toLowerCase() === dealId
        ? {
          ...item,
          creator_response: result.creatorResponse,
          deal_stage: result.creatorResponse === "declined" || result.creatorResponse === "expired"
            ? "read_only_archive" : item.deal_stage,
        } : item));
      setRetry((value) => value + 1);
      if (result.creatorResponse === "accepted" && workspaceReady) {
        router.push(`/deals/${dealId}`);
      }
    } catch {
      if (requestOwner !== authGeneration.current) return;
      setResponseErrors((previous) => ({
        ...previous,
        [dealId]: "We couldn’t confirm this response. Retry the same action or refresh deals to check its status.",
      }));
    } finally {
      if (requestOwner === authGeneration.current) {
        activeResponses.current.delete(dealId);
        setResponseBusyFor((current) => current === dealId ? null : current);
      }
    }
  }

  async function loadMore() {
    if (authMatchesOwner !== true || !cursor || state === "loading" || state === "error" || state === "more"
        || responseBusyFor !== null) return;
    const current = generation.current;
    setState("more");
    try {
      const page = await listCreatorDealPage(client, { before: cursor });
      if (current !== generation.current) return;
      loadedBoundary.current = oldestDealCursor(page.deals) ?? loadedBoundary.current;
      const known = new Set(deals.map((deal) => deal.deal_id.toLowerCase()));
      const freshDeals = page.deals.filter((deal) => !known.has(deal.deal_id.toLowerCase()));
      setDeals((previous) => {
        const known = new Set(previous.map((deal) => deal.deal_id.toLowerCase()));
        return [...previous, ...page.deals.filter((deal) => !known.has(deal.deal_id.toLowerCase()))
          .map((deal) => ({ ...deal, avatarUrl: null }))];
      });
      setPaymentStatuses((previous) => ({ ...previous, ...pendingPaymentStatuses(freshDeals) }));
      setCursor(page.nextCursor);
      setState("ready");
      const [urls, nextPaymentStatuses] = await Promise.all([
        Promise.all(freshDeals.map((deal) => signDealBrandAvatar(client, deal).catch(() => null))),
        loadPaymentStatuses(freshDeals),
      ]);
      if (current === generation.current) {
        const byId = new Map(freshDeals.map((deal, index) => [deal.deal_id.toLowerCase(), urls[index]]));
        setDeals((previous) => previous.map((deal) => byId.has(deal.deal_id.toLowerCase())
          ? { ...deal, avatarUrl: byId.get(deal.deal_id.toLowerCase()) ?? null } : deal));
        setPaymentStatuses((previous) => ({ ...previous, ...nextPaymentStatuses }));
      }
    } catch {
      if (current === generation.current) setState("more_error");
    }
  }

  return <div className={`role-desk role-desk--creator role-desk--${appearance} creator-board creator-deals ${styles.theme}`}>
    <header className={`creator-board__header ${styles.header}`}>
      <img src="/cosign-wordmark-aligned.png" alt="Cosign" />
      <span className="creator-board__header-label">Creator</span>
    </header>
    <main className={`creator-board__main creator-deals__main ${styles.main}`}>
      <WorkspacePageHeading id="creator-deals-heading" className={styles.intro}
        title="My deals"
        actions={notificationsReady && <NotificationEntryLink role="creator" userId={userId} href="/notifications"/>}/>
      <section className="creator-deals__results" aria-labelledby="creator-deals-heading"
        aria-busy={state === "loading" || state === "more"}>
        {state === "loading" && deals.length > 0 &&
          <p className={styles.refreshState} role="status">Updating deal status…</p>}
        {state === "loading" && deals.length === 0 &&
          <p className="creator-board__message" role="status">Loading deals…</p>}
        {state === "error" && <div className="creator-board__message" role="alert">
          <p>{authMatchesOwner === false
            ? "This Creator workspace belongs to a different signed-in account. Sign in with the account that opened this workspace."
            : deals.length > 0
            ? "Couldn’t refresh deal status. Showing your last loaded deals."
            : "Couldn’t load your deals. Check your connection and try again."}</p>
          {authMatchesOwner === false
            ? <Link href="/auth?mode=signin">Sign in</Link>
            : <button type="button" onClick={() => setRetry((value) => value + 1)}>
                {deals.length > 0 ? "Retry refresh" : "Try again"}
              </button>}
        </div>}
        {state !== "loading" && state !== "error" && deals.length === 0 &&
          <div className="creator-deals__empty">
            <div className="creator-deals__empty-copy">
              <h2>No deals yet</h2>
              <p>Accepted campaigns and Brand offers will appear here.</p>
              {boardReady && <Link className={styles.emptyAction} href="/board">Browse campaigns <span aria-hidden="true">→</span></Link>}
            </div>
          </div>}
        {deals.map((deal) => {
          const response = responseStatus(deal);
          const responseText = responseLabel(deal, response);
          const canRespond = response === "pending"
            && isRespondableCreatorOutreachState(deal.outreach_offer_state);
          const attempt = responseAttempts[deal.deal_id.toLowerCase()];
          const paymentSnapshot = paymentStatuses[deal.deal_id.toLowerCase()];
          const paymentStatus = paymentStatusMessage(deal.deal_stage, paymentSnapshot);
          const guidance = response === "pending"
            ? "Accept to express interest. Work starts only after the agreement is signed."
            : paymentStatus === null ? stageGuidance(deal.deal_stage) : null;
          const closed = isClosedDeal(deal.deal_stage);
          const primaryStatus = response === "pending" || response === "declined" || response === "expired" || response === "withdrawn"
            ? responseText ?? stageLabel[deal.deal_stage]
            : response === "accepted" && deal.deal_stage === "accepted_or_outreach"
              ? "Offer accepted" : stageLabel[deal.deal_stage];
          return <article key={deal.deal_id} className={`creator-deals__card ${styles.dealCard} ${deal.deal_origin === "brand_outreach" ? styles.outreachDeal : ""}`}
            data-stage={deal.deal_stage} data-response={response ?? undefined}>
            <div className={styles.cardTop}>
              <div className={`creator-board__brand-row ${styles.brandRow}`}>
                <span className="creator-board__brand">
                  {deal.avatarUrl && <span className="creator-board__brand-avatar" aria-hidden="true">
                    <img src={deal.avatarUrl} alt="" />
                  </span>}
                  <span className="creator-board__brand-name">{deal.brand_display_name}</span>
                </span>
                <span className={`creator-board__type creator-board__type--${deal.campaign_type}`}>
                  {kindLabel[deal.campaign_type]}
                </span>
              </div>
              <h2 className={styles.dealTitle}>{deal.title || "Campaign"}</h2>
            </div>
            <div className={styles.cardContent}>
              <div className={styles.statusTags}>
                <p className="creator-deals__stage" data-stage={deal.deal_stage}
                  data-response={response ?? undefined}>{primaryStatus}</p>
              </div>
              {paymentStatus && <div className={styles.nextStep}>
                <span className={styles.nextStepLabel}>Payment status</span>
                <p className="creator-deals__note"
                  role={paymentSnapshot?.state === "error" ? "alert" : "status"}>
                  {paymentStatus}
                </p>
                {paymentSnapshot?.state === "error" && <button type="button"
                  className={styles.responseRefresh}
                  disabled={state === "loading" || state === "more"}
                  aria-label="Refresh payment status"
                  onClick={() => setRetry((value) => value + 1)}>Refresh</button>}
              </div>}
              {guidance && <div className={styles.nextStep}>
                <span className={styles.nextStepLabel}>Next step</span>
                <p className="creator-deals__note">{guidance}</p>
              </div>}
            </div>
            {deal.deal_origin === "brand_outreach" && <details className={styles.outreachReview}>
              <summary>{response === "pending" ? "Review campaign brief" : "View campaign brief"}</summary>
              <CreatorOutreachBriefReview key={`${deal.deal_id}:${deal.campaign_version}`}
                deal={deal} client={client} />
            </details>}
            {canRespond && <section className={styles.responseSection}
              aria-busy={responseBusyFor === deal.deal_id.toLowerCase()}
              aria-label={`Respond to ${deal.brand_display_name} offer`}>
              {deal.outreach_expires_at && <p className={styles.responseDeadline}>
                Respond by <time dateTime={deal.outreach_expires_at}>
                  {new Intl.DateTimeFormat(undefined, { dateStyle: "medium" })
                    .format(new Date(deal.outreach_expires_at))}
                </time>
              </p>}
              {attempt ? <div className={styles.responseRetry}
                role={responseErrors[deal.deal_id.toLowerCase()] ? "alert" : "status"}>
                <p>{responseErrors[deal.deal_id.toLowerCase()]
                  ?? "Your response may have saved. Retry the same action or refresh status."}</p>
                <div className={styles.responseActions}>
                  <button type="button" className={styles.responseAccept}
                    disabled={responseBusyFor !== null}
                    onClick={() => void sendOutreachResponse(deal, attempt.action)}>
                    {responseBusyFor === deal.deal_id.toLowerCase() ? "Saving…"
                      : `Retry ${attempt.action === "accept" ? "acceptance" : "decline"}`}
                  </button>
                  <button type="button" className={styles.responseRefresh}
                    disabled={responseBusyFor !== null}
                    onClick={() => setRetry((value) => value + 1)}>Refresh status</button>
                </div>
              </div> : declineConfirmationFor === deal.deal_id.toLowerCase()
                ? <div className={styles.declineConfirmation} role="group" aria-label="Confirm offer decline">
                  <p>Declining closes this offer and archives its unsigned deal.</p>
                  <div className={styles.responseActions}>
                    <button type="button" className={styles.responseDecline}
                      disabled={responseBusyFor !== null || !responseAttemptsReady || now === null}
                      onClick={() => void sendOutreachResponse(deal, "decline")}>
                      {responseBusyFor === deal.deal_id.toLowerCase() ? "Saving…" : "Confirm decline"}
                    </button>
                    <button type="button" className={styles.responseRefresh}
                      disabled={responseBusyFor !== null}
                      onClick={() => setDeclineConfirmationFor(null)}>Cancel</button>
                  </div>
                </div> : <div className={styles.responseActions}>
                  <button type="button" className={styles.responseAccept}
                    disabled={!responseAttemptsReady || now === null || responseBusyFor !== null}
                    onClick={() => void sendOutreachResponse(deal, "accept")}>
                    {responseBusyFor === deal.deal_id.toLowerCase() ? "Saving…" : "Accept offer"}
                  </button>
                  <button type="button" className={styles.responseDeclineLink}
                    disabled={!responseAttemptsReady || now === null || responseBusyFor !== null}
                    onClick={() => setDeclineConfirmationFor(deal.deal_id.toLowerCase())}>Decline</button>
                </div>}
            </section>}
            <footer className={styles.cardFooter}>
              <small className={styles.dealDate}>
                {deal.deal_origin === "brand_outreach" ? "Received" : "Accepted"}
                {" "}{new Date(deal.accepted_at).toLocaleDateString()}
              </small>
              <div className={styles.actions}>
                {workspaceReady && !(deal.deal_origin === "brand_outreach" && response === "pending")
                  && <Link className={styles.primaryAction}
                    href={`/deals/${deal.deal_id}`}>{dealActionLabel(deal.deal_stage)} <span aria-hidden="true">→</span></Link>}
                {chatReady && <Link className={styles.secondaryAction}
                  href={`/deals/${deal.deal_id}/messages`}>
                  {closed ? "Conversation history" : "Conversation"}
                </Link>}
                {roomReady && <Link className={styles.secondaryAction}
                  href={`/deals/${deal.deal_id}/room`}>
                  {closed ? "Campaign history" : "Campaign room"}
                </Link>}
              </div>
            </footer>
          </article>;
        })}
        {cursor && <div className={styles.pagination}>
          {state === "more_error" && <p id="creator-deals-more-error"
            className={styles.paginationError} role="alert">
            Couldn’t load more deals.
          </p>}
          {state === "more" && <p className={styles.paginationStatus} role="status">
            Loading more deals…
          </p>}
          <button type="button" className="creator-board__more"
            disabled={state === "loading" || state === "error" || state === "more"
              || responseBusyFor !== null}
            aria-label={state === "more_error" ? "Retry loading more deals" : "Load more deals"}
            aria-describedby={state === "more_error" ? "creator-deals-more-error" : undefined}
            onClick={() => void loadMore()}>
            {state === "more_error" ? "Try again" : "Load more deals"}
          </button>
        </div>}
      </section>
    </main>
    <DeskNavigation role="creator" current="Deals" identityName={identityName}
      ready={{ Desk: deskReady, Board: boardReady, Deals: true, Community: communityReady }}/>
  </div>;
}
