"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { CreatorDealStage } from "@/lib/supabase/creator-deals";
import {
  approveDealCompletion, createDealPaymentObligation,
  collectStripeTestPaymentIntent,
  getDealPaymentPreflight, listDealPaymentEventHistory, markDealCompletion,
  prepareStripeTestPaymentIntent, stripeTestPaymentCollectionPreviewEnabled,
  stripeTestPaymentIntentPreviewEnabled,
  StripeTestPaymentIntentError, type StripeTestPaymentIntentReceipt,
  listDealPaymentCycles, listDealPaymentCycleWork, isPaymentCycleReadyForTestCheckout,
  type DealPaymentCycle, type DealPaymentCycleWork, type DealPaymentHistoryEvent, type DealPaymentPreflight,
  type StripeTestPaymentCollectionSession,
} from "@/lib/supabase/deal-payments";
import { loadDealStage } from "@/lib/supabase/deal-messages";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { isDealReadAccessDenied } from "@/lib/supabase/deal-access";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { stripStripePaymentReturnParameters } from "@/lib/supabase/stripe-payment-return-url.mjs";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import { StripeTestPaymentCheckout } from "./stripe-test-payment-checkout";
import { DealCompletionDisputePanel } from "./deal-completion-dispute-panel";
import styles from "./deal-payment-status-panel.module.css";

type Role = "creator" | "brand";
type PaymentAction =
  | "mark_completion" | "approve_completion" | "create_obligation"
  | "report_sent" | "withdraw_report";
type PendingAction = {
  dealId: string;
  action: PaymentAction;
  requestId: string;
  expectedVersion: number;
};

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const completionStage: CreatorDealStage = "creator_marked_complete";
const actionableStages = new Set<CreatorDealStage>([
  "in_progress", "creator_marked_complete", "approved", "payment_due",
  "payment_in_progress", "completed", "brand_dispute",
]);

function validPending(value: unknown, dealId: string): value is PendingAction {
  if (!value || typeof value !== "object") return false;
  const row = value as Partial<PendingAction>;
  return row.dealId === dealId && uuid.test(row.requestId ?? "") &&
    Number.isSafeInteger(row.expectedVersion) && (row.expectedVersion ?? 0) > 0 &&
    ["mark_completion", "approve_completion", "create_obligation", "report_sent",
      "withdraw_report"].includes(row.action ?? "");
}

function money(amountMinor: number, currency: string): string {
  const digits = new Intl.NumberFormat("en", { style: "currency", currency })
    .resolvedOptions().maximumFractionDigits ?? 2;
  return new Intl.NumberFormat(undefined, { style: "currency", currency })
    .format(amountMinor / (10 ** digits));
}

function paymentHistoryTitle(event: DealPaymentHistoryEvent): string {
  switch (event.event_type) {
    case "obligation_created": return "Payment obligation recorded";
    case "brand_submission_reported": return "Brand reported transfer sent";
    case "brand_submission_cancellation_reported": return "Brand withdrew transfer report";
    case "funds_received": return "Provider confirmed funds received";
    case "funds_cleared": return "Provider confirmed funds cleared";
    case "funding_returned_to_brand": return "Provider reported funds returned";
    case "funding_refund_recorded": return "Provider confirmed a Brand refund";
    case "funding_chargeback_recorded": return "Provider confirmed a lost chargeback";
  }
}

function paymentHistoryDate(value: string): string {
  return new Intl.DateTimeFormat(undefined, {
    dateStyle: "medium", timeStyle: "short",
  }).format(new Date(value));
}

function completionApprovalNotice(cycles: DealPaymentCycle[] | null): string {
  if (cycles?.length === 1 && cycles[0].cycle_state === "payment_due") {
    return "Completion approved. Payment is due under the signed contract.";
  }
  if (cycles && cycles.length > 1) return "Completion approved. See the installment dates below.";
  return "Completion approved. Check payment status for the signed terms.";
}

function errorMessage(error: unknown): string {
  const code = typeof error === "object" && error !== null && "code" in error
    ? String(error.code) : "";
  const message = typeof error === "object" && error !== null && "message" in error
    ? String(error.message) : "";
  if (code === "40001") return "The deal changed. Refresh before making another update.";
  if (code === "42501" && message.includes("brand_payment_permission_required")) {
    return "Your Brand role can’t manage spending for this campaign. Ask a workspace owner to update your access.";
  }
  if (code === "42501" && message.includes("deal_completion_unavailable")) {
    return "Your Brand role can’t review this deal. Ask a workspace owner to check your campaign access.";
  }
  if (code === "42501" || code === "28000") return "This action is not available for this account.";
  if (code === "55000") {
    if (message.includes("cosign_payment_processing_not_live")) {
      return "Cosign payments aren’t available yet. No payment was recorded; don’t arrange payment outside Cosign.";
    }
    return "The deal is not ready for this action. Check the deliverable approvals and signed contract.";
  }
  if (code === "23505") return "This request conflicts with an earlier update.";
  if (code === "22023") return "The signed contract terms cannot be tracked by Cosign yet.";
  return "The result is uncertain. Retry the same request to confirm it.";
}

function statusCopy(details: DealPaymentPreflight, stage: CreatorDealStage, role: Role): string {
  if (stage === "brand_dispute") {
    const pauseNote = "Payment actions are paused while the deal is under review.";
    if (details.funding_status === "cleared") return `Funds cleared · verified by provider. ${pauseNote}`;
    if (details.funding_status === "received") return `Funds received · verified by provider. ${pauseNote}`;
    if (details.funding_status === "returned") return `Funds returned · verified by provider. ${pauseNote}`;
    if (details.submission_status === "brand_reported_sent") {
      return `Historical Brand transfer report. Receipt is not verified by Cosign. ${pauseNote}`;
    }
    if (details.submission_status === "brand_reported_cancelled") {
      return `The Brand withdrew its transfer report. Receipt is not verified. ${pauseNote}`;
    }
    if (details.obligation_id) {
      return `The signed payment obligation is recorded. No Cosign payment receipt is recorded. ${pauseNote}`;
    }
    return "Completion is under review. Payment actions are paused. Cosign does not move or hold funds.";
  }
  if (details.obligation_id) {
    if (details.funding_status === "cleared") return "Funds cleared · verified by provider";
    if (details.funding_status === "received") return "Funds received · verified by provider";
    if (details.funding_status === "returned") return "Funds returned · verified by provider";
    if (details.submission_status === "brand_reported_sent") {
      return role === "brand"
        ? "Historical transfer report from your workspace. Receipt is not verified by Cosign."
        : "Historical Brand transfer report. Receipt is not verified by Cosign.";
    }
    if (details.submission_status === "brand_reported_cancelled") {
      return role === "brand"
        ? "Historical transfer report withdrawn. Receipt is not verified."
        : "The Brand withdrew a historical transfer report. Receipt is not verified.";
    }
    return "Cosign checkout isn’t available yet. Don’t arrange payment outside Cosign.";
  }
  if (details.reason_code === "unsupported_contract_payment_terms") {
    if (stage === "creator_marked_complete") {
      return "Review the submitted work below. Cosign checkout doesn’t support this signed schedule yet; contact Cosign before payment is due.";
    }
    return "Cosign checkout doesn’t support this signed payment schedule yet. Contact Cosign before payment is due.";
  }
  if (details.reason_code === "signed_contract_required") {
    return "A signed current contract is required before completion can be approved.";
  }
  if (details.can_create_obligation && stage === "payment_due" && role === "brand") {
    return "Payment is due. Record the signed obligation here; Cosign checkout isn’t available yet.";
  }
  if (details.reason_code === "brand_action_required") {
    return "Payment is due. The Brand can record the obligation; Cosign has not verified a transfer.";
  }
  if (details.reason_code === "brand_payment_permission_required") {
    return "Your Brand role can’t record this payment obligation. Ask a workspace owner for campaign spending access.";
  }
  if (stage === "creator_marked_complete") return "The Creator submitted completion. Brand approval is pending.";
  if (stage === "in_progress") return "All pinned deliverables must be approved before the Creator can submit completion.";
  if (details.reason_code === "deal_not_payment_due") return "Payment tracking starts after Brand completion approval.";
  return "Payment status is not available yet.";
}

export function DealPaymentStatusPanel({ dealId, userId, role, initialStage,
  expectedWorkspaceId, onStageChange, disputesReady = false, disputeNotificationId,
  creatorCompletionReady = false }: {
  dealId: string;
  userId: string;
  role: Role;
  disputesReady?: boolean;
  disputeNotificationId?: string;
  creatorCompletionReady?: boolean;
  initialStage?: CreatorDealStage;
  expectedWorkspaceId?: string;
  onStageChange?: (stage: CreatorDealStage) => void;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const storageKey = `cosign:deal-payment-action:${role}:${userId}:${dealId}`;
  const [loadedStage, setStage] = useState<{ dealId: string; value: CreatorDealStage } | null>(
    initialStage ? { dealId, value: initialStage } : null,
  );
  const stage = loadedStage?.dealId === dealId ? loadedStage.value : initialStage ?? null;
  const [loadedDetails, setDetails] = useState<{ userId: string; value: DealPaymentPreflight } | null>(null);
  const details = loadedDetails?.userId === userId && loadedDetails.value.deal_id === dealId
    ? loadedDetails.value : null;
  const [loadedPaymentCycles, setPaymentCycles] = useState<{ dealId: string; userId: string; rows: DealPaymentCycle[] } | null>(null);
  const paymentCycles = loadedPaymentCycles?.dealId === dealId && loadedPaymentCycles.userId === userId
    ? loadedPaymentCycles.rows : null;
  const [loadedCycleWork, setCycleWork] = useState<{ dealId: string; userId: string; rows: DealPaymentCycleWork[] } | null>(null);
  const cycleWork = loadedCycleWork?.dealId === dealId && loadedCycleWork.userId === userId
    ? loadedCycleWork.rows : null;
  const [disputeActionPending, setDisputeActionPending] = useState(false);
  const [pending, setPending] = useState<PendingAction | null>(null);
  const [loading, setLoading] = useState(true);
  const [failed, setFailed] = useState(false);
  const [accessDenied, setAccessDenied] = useState(false);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");
  const refreshSequence = useRef(0);
  const historySequence = useRef(0);
  const [historyOpen, setHistoryOpen] = useState(false);
  const [historyEvents, setHistoryEvents] = useState<DealPaymentHistoryEvent[]>([]);
  const [historyLoaded, setHistoryLoaded] = useState(false);
  const [historyCursor, setHistoryCursor] = useState<number | null>(null);
  const [historyHasMore, setHistoryHasMore] = useState(false);
  const [historyLoading, setHistoryLoading] = useState(false);
  const [historyFailed, setHistoryFailed] = useState(false);
  const [historyRetryCursor, setHistoryRetryCursor] = useState<number | null>(null);
  const [historyRetryAppend, setHistoryRetryAppend] = useState(false);
  const [stripeTestIntentReceipt, setStripeTestIntentReceipt] = useState<StripeTestPaymentIntentReceipt | null>(null);
  const [stripeTestIntentNotice, setStripeTestIntentNotice] = useState("");
  const [stripeTestIntentConfirmation, setStripeTestIntentConfirmation] = useState(false);
  const [stripeTestIntentBusy, setStripeTestIntentBusy] = useState(false);
  const stripeTestIntentSequence = useRef(0);
  const [stripeTestCollectionSession, setStripeTestCollectionSession] = useState<StripeTestPaymentCollectionSession | null>(null);
  const [stripeTestCollectionConfirmation, setStripeTestCollectionConfirmation] = useState(false);

  const storePending = useCallback((attempt: PendingAction | null) => {
    setPending(attempt);
    try {
      if (attempt) window.sessionStorage.setItem(storageKey, JSON.stringify(attempt));
      else window.sessionStorage.removeItem(storageKey);
    } catch { /* Keep this attempt in memory; the RPC remains idempotent. */ }
  }, [storageKey]);

  const clearRestrictedPaymentDetails = useCallback(() => {
    setAccessDenied(true);
    setDetails(null);
    setPaymentCycles(null);
    setCycleWork(null);
    setNotice("");
    historySequence.current += 1;
    setHistoryOpen(false);
    setHistoryEvents([]);
    setHistoryLoaded(false);
    setHistoryCursor(null);
    setHistoryHasMore(false);
    setHistoryLoading(false);
    setHistoryFailed(false);
    stripeTestIntentSequence.current += 1;
    setStripeTestIntentReceipt(null);
    setStripeTestIntentNotice("");
    setStripeTestIntentConfirmation(false);
    setStripeTestCollectionSession(null);
    setStripeTestCollectionConfirmation(false);
    setStripeTestIntentBusy(false);
  }, []);

  const refresh = useCallback(async (background = false) => {
    const sequence = ++refreshSequence.current;
    if (!background) {
      setLoading(true);
      setFailed(false);
    }
    try {
      const [nextStage, nextDetails, schedule] = await runWithOwnerAccess(
        client, userId, (ownerClient) => Promise.all([
          loadDealStage(ownerClient, dealId, expectedWorkspaceId),
          getDealPaymentPreflight(ownerClient, dealId),
          (async () => {
            const cycles = await listDealPaymentCycles(ownerClient, dealId).catch(() => null);
            const work = cycles && cycles.length > 1
              ? await listDealPaymentCycleWork(ownerClient, dealId, cycles).catch(() => null)
              : null;
            return { cycles, work };
          })(),
        ]));
      const nextCycles = schedule.cycles;
      if (sequence !== refreshSequence.current) return null;
      setAccessDenied(false);
      setFailed(false);
      setStage({ dealId, value: nextStage });
      setDetails({ userId, value: nextDetails });
      setPaymentCycles(nextCycles ? { dealId, userId, rows: nextCycles } : null);
      setCycleWork(schedule.work ? { dealId, userId, rows: schedule.work } : null);
      if (nextCycles && nextCycles.length > 1 && !schedule.work) {
        setStripeTestCollectionSession(null);
        setStripeTestCollectionConfirmation(false);
      }
      onStageChange?.(nextStage);
      return { nextStage, nextDetails, nextCycles, nextWork: schedule.work };
    } catch (cause) {
      if (sequence === refreshSequence.current) {
        if (isDealReadAccessDenied(cause)) clearRestrictedPaymentDetails();
        else if (!background) setFailed(true);
      }
      return null;
    } finally {
      if (sequence === refreshSequence.current) setLoading(false);
    }
  }, [clearRestrictedPaymentDetails, client, dealId, expectedWorkspaceId, onStageChange, userId]);

  const loadHistoryPage = useCallback(async (
    beforeEventId: number | null = null,
    append = false,
  ) => {
    if (!details?.obligation_id || historyLoading) return;
    const sequence = ++historySequence.current;
    setHistoryLoading(true);
    setHistoryFailed(false);
    setHistoryRetryCursor(beforeEventId);
    setHistoryRetryAppend(append);
    try {
      const page = await runWithOwnerAccess(client, userId, (ownerClient) =>
        listDealPaymentEventHistory(ownerClient, { dealId, beforeEventId, limit: 25 }));
      if (sequence !== historySequence.current) return;
      setHistoryEvents((previous) => append ? [...previous, ...page.events] : page.events);
      setHistoryCursor(page.nextBeforeEventId);
      setHistoryHasMore(page.hasMore);
      setHistoryLoaded(true);
    } catch (cause) {
      if (sequence === historySequence.current) {
        if (isDealReadAccessDenied(cause)) {
          refreshSequence.current += 1;
          setLoading(false);
          clearRestrictedPaymentDetails();
        } else setHistoryFailed(true);
      }
    } finally {
      if (sequence === historySequence.current) setHistoryLoading(false);
    }
  }, [clearRestrictedPaymentDetails, client, dealId, details?.obligation_id, historyLoading, userId]);

  useEffect(() => {
    if (initialStage) setStage({ dealId, value: initialStage });
  }, [dealId, initialStage]);

  useEffect(() => {
    historySequence.current += 1;
    stripeTestIntentSequence.current += 1;
    setHistoryOpen(false);
    setHistoryEvents([]);
    setHistoryLoaded(false);
    setHistoryCursor(null);
    setHistoryHasMore(false);
    setHistoryLoading(false);
    setHistoryFailed(false);
    setStripeTestIntentReceipt(null);
    setStripeTestIntentNotice("");
    setStripeTestIntentConfirmation(false);
    setStripeTestCollectionSession(null);
    setStripeTestCollectionConfirmation(false);
    setStripeTestIntentBusy(false);
    setPaymentCycles(null);
    setCycleWork(null);
  }, [dealId, userId, role]);

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() === userId.toLowerCase()) return;
      refreshSequence.current += 1;
      setLoading(false);
      clearRestrictedPaymentDetails();
    });
    return () => subscription.unsubscribe();
  }, [clearRestrictedPaymentDetails, client, userId]);

  useEffect(() => {
    if (role !== "brand" || accessDenied || !details || loading || busy || stripeTestIntentBusy) return;
    let running = false;
    const check = () => {
      if (running || document.visibilityState !== "visible" || navigator.onLine === false) return;
      running = true;
      void refresh(true).finally(() => { running = false; });
    };
    const stop = startVisibleOnlineRefreshPoll(check);
    window.addEventListener("focus", check);
    document.addEventListener("visibilitychange", check);
    return () => {
      stop();
      window.removeEventListener("focus", check);
      document.removeEventListener("visibilitychange", check);
    };
  }, [accessDenied, busy, details, loading, refresh, role, stripeTestIntentBusy]);

  useEffect(() => {
    let active = true;
    let savedAttempt: PendingAction | null = null;
    let stripeReturned = false;
    let returnedPaymentObligationID: string | null = null;
    setLoading(true);
    setFailed(false);
    try {
      const returnState = stripStripePaymentReturnParameters(window.location.href);
      if (returnState.hadStripeReturn) {
        stripeReturned = true;
        returnedPaymentObligationID = returnState.returnedObligationID ?? null;
        window.history.replaceState(window.history.state, "", returnState.cleanURL);
        setStripeTestCollectionSession(null);
        setStripeTestCollectionConfirmation(false);
        setStripeTestIntentNotice("Stripe returned from the test checkout. Checking for Cosign’s verified payment update…");
      }
    } catch {
      // Continue the ordinary status refresh if the browser URL cannot be rewritten.
    }
    try {
      const saved: unknown = JSON.parse(window.sessionStorage.getItem(storageKey) ?? "null");
      if (saved === null) setPending(null);
      else if (validPending(saved, dealId)) {
        savedAttempt = saved;
        setPending(saved);
      }
      else throw new Error("Invalid saved payment action.");
    } catch {
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Storage unavailable. */ }
      setPending(null);
    }
    refresh().then((fresh) => {
      if (!active) return;
      if (!fresh) {
        if (stripeReturned) {
          setStripeTestIntentNotice("Stripe returned, but Cosign could not verify payment status yet. Refresh this deal before trying again.");
        }
        return;
      }
      const { nextStage, nextDetails, nextCycles } = fresh;
      if (stripeReturned) {
        void (async () => {
          let current: Awaited<ReturnType<typeof refresh>> = fresh;
          const delays = [800, 1400, 2400, 3800];
          for (const delay of delays) {
            const returnedCycle = current && returnedPaymentObligationID
              ? current.nextCycles?.find((cycle) => cycle.obligation_id === returnedPaymentObligationID)
              : undefined;
            const returnedObligationIsVerified = current && (returnedPaymentObligationID
              ? current.nextDetails.obligation_id === returnedPaymentObligationID &&
                (current.nextDetails.funding_status === "received" || current.nextDetails.funding_status === "cleared")
              : current.nextDetails.funding_status === "received" || current.nextDetails.funding_status === "cleared");
            if (current && (
              returnedCycle?.cycle_state === "processing" ||
              returnedCycle?.cycle_state === "paid" || returnedObligationIsVerified
            )) {
              if (active) setStripeTestIntentNotice("Stripe’s verified update is recorded on this deal.");
              return;
            }
            await new Promise((resolve) => window.setTimeout(resolve, delay));
            if (!active) return;
            current = await refresh();
          }
          if (active) {
            setStripeTestIntentNotice("Stripe returned, but Cosign has not verified payment yet. Refresh this deal before trying again.");
          }
        })();
      }
      const attempt = savedAttempt;
      if (!attempt) return;
      const legacyTransferAction = attempt.action === "report_sent" || attempt.action === "withdraw_report";
      const confirmed = attempt.action === "mark_completion"
        ? nextStage === "creator_marked_complete"
        : attempt.action === "approve_completion"
          ? nextStage === "payment_due" || nextStage === "approved"
          : attempt.action === "create_obligation"
            ? nextDetails.obligation_id !== null &&
              nextDetails.contract_version === attempt.expectedVersion
            : attempt.action === "report_sent"
              ? nextDetails.submission_status === "brand_reported_sent"
              : nextDetails.submission_status === "brand_reported_cancelled";
      if (confirmed) {
        storePending(null);
        setNotice(legacyTransferAction
          ? "A historical transfer report is recorded; receipt remains unverified."
          : attempt.action === "mark_completion"
          ? "Completion sent to the Brand for review."
          : attempt.action === "approve_completion"
            ? nextStage === "approved"
              ? "Completion approved. Cosign checkout doesn’t support this signed schedule yet; contact Cosign before payment is due."
              : completionApprovalNotice(nextCycles)
            : "The saved payment update is confirmed.");
      } else if (legacyTransferAction) {
        storePending(null);
        setNotice("The saved transfer update was discarded. Cosign checkout isn’t available yet.");
      }
    }).catch(() => {
      if (active) { setFailed(true); setLoading(false); }
    });
    return () => { active = false; refreshSequence.current += 1; };
  }, [dealId, refresh, storageKey, storePending]);

  async function perform(attempt: PendingAction) {
    if (busy || stripeTestIntentBusy || accessDenied) return;
    if (attempt.action === "report_sent" || attempt.action === "withdraw_report") {
      storePending(null);
      setNotice("This saved transfer update can’t be retried. Cosign checkout isn’t available yet.");
      return;
    }
    setBusy(true);
    setNotice("");
    try {
      let unsupportedPaymentTerms = false;
      switch (attempt.action) {
        case "mark_completion":
          await runWithOwnerAccess(client, userId, (ownerClient) => markDealCompletion(ownerClient, attempt));
          break;
        case "approve_completion": {
          const result = await runWithOwnerAccess(client, userId, (ownerClient) =>
            approveDealCompletion(ownerClient, attempt));
          unsupportedPaymentTerms = result.payment_blocker !== null;
          break;
        }
        case "create_obligation":
          await runWithOwnerAccess(client, userId, (ownerClient) => createDealPaymentObligation(ownerClient, {
            dealId, expectedContractVersion: attempt.expectedVersion,
            requestId: attempt.requestId,
          }));
          break;
      }
      const fresh = await refresh();
      storePending(null);
      setNotice(attempt.action === "mark_completion"
        ? "Completion sent to the Brand for review."
        : attempt.action === "approve_completion"
          ? unsupportedPaymentTerms
            ? "Completion approved. Cosign checkout doesn’t support this signed schedule yet; contact Cosign before payment is due."
            : completionApprovalNotice(fresh?.nextCycles ?? paymentCycles)
            : "Payment obligation recorded from the signed contract.");
    } catch (error) {
      const code = typeof error === "object" && error !== null && "code" in error
        ? String(error.code) : "";
      if (["40001", "42501", "28000", "55000", "22023", "23505"].includes(code)) {
        storePending(null);
        setNotice(errorMessage(error));
        await refresh();
      } else {
        setNotice(errorMessage(error));
        try {
          const fresh = await refresh();
          if (!fresh) throw new Error("Refresh superseded by a newer request.");
          const confirmed = attempt.action === "mark_completion"
            ? fresh.nextStage === "creator_marked_complete"
            : attempt.action === "approve_completion"
              ? fresh.nextStage === "payment_due" || fresh.nextStage === "approved"
              : fresh.nextDetails.obligation_id !== null;
          if (confirmed) {
            storePending(null);
            setNotice("The saved update is confirmed.");
          }
        } catch { setFailed(true); }
      }
    } finally { setBusy(false); }
  }

  function begin(action: PaymentAction, expectedVersion: number) {
    if (busy || stripeTestIntentBusy || pending || !Number.isSafeInteger(expectedVersion) || expectedVersion < 1) return;
    const attempt: PendingAction = { dealId, action, expectedVersion, requestId: crypto.randomUUID() };
    storePending(attempt);
    void perform(attempt);
  }

  const selectedPaymentCycle = details?.obligation_id
    ? paymentCycles?.find((cycle) => cycle.obligation_id === details.obligation_id)
    : undefined;
  const cycleCanBePaid = isPaymentCycleReadyForTestCheckout(paymentCycles, cycleWork, details);
  const paymentStageCanBePaid = stage === "payment_due" || stage === "payment_in_progress" ||
    (stage === "in_progress" && selectedPaymentCycle?.cycle_state === "payment_due");

  const canPrepareStripeTestIntent = stripeTestPaymentIntentPreviewEnabled() &&
    !stripeTestPaymentCollectionPreviewEnabled() &&
    role === "brand" && paymentStageCanBePaid && cycleCanBePaid &&
    !!details?.obligation_id && details.funding_status === "not_received" &&
    details.submission_status === "not_reported";

  const canCollectStripeTestPayment = stripeTestPaymentCollectionPreviewEnabled() &&
    role === "brand" && paymentStageCanBePaid && cycleCanBePaid &&
    !!details?.obligation_id && details.funding_status === "not_received" &&
    details.submission_status === "not_reported";

  async function prepareStripeTestIntent() {
    if (!canPrepareStripeTestIntent || !details?.obligation_id ||
        details.amount_minor === null || details.currency_code === null ||
        busy || stripeTestIntentBusy || loading || failed || pending) return;
    const requestedDealId = dealId;
    const requestedUserId = userId;
    const obligationId = details.obligation_id;
    const amountMinor = details.amount_minor;
    const currencyCode = details.currency_code;
    const sequence = ++stripeTestIntentSequence.current;
    const isCurrent = () => sequence === stripeTestIntentSequence.current &&
      requestedDealId === dealId && requestedUserId === userId;
    setStripeTestIntentBusy(true);
    setStripeTestIntentNotice("");
    try {
      const firstOwnerCheck = await client.auth.getUser();
      if (firstOwnerCheck.error || firstOwnerCheck.data.user?.id.toLowerCase() !== requestedUserId.toLowerCase()) {
        throw new StripeTestPaymentIntentError("unavailable");
      }
      const fresh = await refresh();
      if (!isCurrent()) return;
      const freshCycle = fresh?.nextDetails.obligation_id
        ? fresh.nextCycles?.find((cycle) => cycle.obligation_id === fresh.nextDetails.obligation_id)
        : undefined;
      const freshStageCanBePaid = fresh && (
        fresh.nextStage === "payment_due" || fresh.nextStage === "payment_in_progress" ||
        (fresh.nextStage === "in_progress" && freshCycle?.cycle_state === "payment_due")
      );
      if (!fresh) throw new StripeTestPaymentIntentError("unavailable");
      if (role !== "brand" ||
          !freshStageCanBePaid ||
          !isPaymentCycleReadyForTestCheckout(fresh.nextCycles, fresh.nextWork, fresh.nextDetails) ||
          fresh.nextDetails.obligation_id !== obligationId ||
          fresh.nextDetails.amount_minor !== amountMinor ||
          fresh.nextDetails.currency_code !== currencyCode ||
          fresh.nextDetails.funding_status !== "not_received" ||
          fresh.nextDetails.submission_status !== "not_reported") {
        throw new StripeTestPaymentIntentError("not_eligible");
      }
      const receipt = await runWithOwnerAccess(client, requestedUserId, (ownerClient) =>
        prepareStripeTestPaymentIntent(ownerClient, { obligationId, amountMinor, currencyCode }));
      if (!isCurrent()) return;
      const secondOwnerCheck = await client.auth.getUser();
      if (!isCurrent()) return;
      if (secondOwnerCheck.error || secondOwnerCheck.data.user?.id.toLowerCase() !== requestedUserId.toLowerCase()) {
        setStripeTestIntentReceipt(null);
        setStripeTestIntentNotice("Your sign-in changed. Refresh this deal before continuing.");
        return;
      }
      setStripeTestIntentReceipt(receipt);
      setStripeTestIntentConfirmation(false);
      setStripeTestIntentNotice("Test record ready. No payment was confirmed and no funds moved.");
    } catch (error) {
      if (!isCurrent()) return;
      if (error instanceof StripeTestPaymentIntentError) {
        setStripeTestIntentNotice(error.code === "needs_reconciliation"
          ? "The earlier Staging test request needs reconciliation. Contact support before starting another."
          : error.code === "not_eligible"
            ? "This signed payment is no longer eligible for a Staging test record. Refresh the deal."
            : error.code === "brand_business_verification_required"
              ? "The Brand must complete business verification before paying. No payment was taken."
            : error.code === "brand_payment_permission_required"
              ? "Your Brand role doesn’t have permission to manage campaign spending. Ask a workspace owner to update your access."
            : error.code === "quote_unavailable"
              ? "A verified Staging payment quote isn’t available for this currency yet. No payment was collected."
            : "Staging Test payments are unavailable or the result could not be confirmed.");
      } else {
        setStripeTestIntentNotice("The result could not be confirmed. Check this same obligation again before retrying. No payment was collected.");
      }
    } finally {
      if (isCurrent()) setStripeTestIntentBusy(false);
    }
  }

  async function beginStripeTestCollection() {
    if (!canCollectStripeTestPayment || !details?.obligation_id ||
        details.amount_minor === null || details.currency_code === null ||
        busy || stripeTestIntentBusy || loading || failed || pending) return;
    const requestedDealId = dealId;
    const requestedUserId = userId;
    const obligationId = details.obligation_id;
    const amountMinor = details.amount_minor;
    const currencyCode = details.currency_code;
    const sequence = ++stripeTestIntentSequence.current;
    const isCurrent = () => sequence === stripeTestIntentSequence.current &&
      requestedDealId === dealId && requestedUserId === userId;
    setStripeTestIntentBusy(true);
    setStripeTestIntentNotice("");
    try {
      const firstOwnerCheck = await client.auth.getUser();
      if (firstOwnerCheck.error || firstOwnerCheck.data.user?.id.toLowerCase() !== requestedUserId.toLowerCase()) {
        throw new StripeTestPaymentIntentError("collection_unavailable");
      }
      const fresh = await refresh();
      if (!isCurrent()) return;
      const freshCycle = fresh?.nextDetails.obligation_id
        ? fresh.nextCycles?.find((cycle) => cycle.obligation_id === fresh.nextDetails.obligation_id)
        : undefined;
      const freshStageCanBePaid = fresh && (
        fresh.nextStage === "payment_due" || fresh.nextStage === "payment_in_progress" ||
        (fresh.nextStage === "in_progress" && freshCycle?.cycle_state === "payment_due")
      );
      if (!fresh) throw new StripeTestPaymentIntentError("collection_unavailable");
      if (role !== "brand" ||
          !freshStageCanBePaid ||
          !isPaymentCycleReadyForTestCheckout(fresh.nextCycles, fresh.nextWork, fresh.nextDetails) ||
          fresh.nextDetails.obligation_id !== obligationId ||
          fresh.nextDetails.amount_minor !== amountMinor ||
          fresh.nextDetails.currency_code !== currencyCode ||
          fresh.nextDetails.funding_status !== "not_received" ||
          fresh.nextDetails.submission_status !== "not_reported") {
        throw new StripeTestPaymentIntentError("not_eligible");
      }
      const session = await runWithOwnerAccess(client, requestedUserId, (ownerClient) =>
        collectStripeTestPaymentIntent(ownerClient, { obligationId, amountMinor, currencyCode }));
      if (!isCurrent()) return;
      const secondOwnerCheck = await client.auth.getUser();
      if (!isCurrent()) return;
      if (secondOwnerCheck.error || secondOwnerCheck.data.user?.id.toLowerCase() !== requestedUserId.toLowerCase()) {
        setStripeTestCollectionSession(null);
        setStripeTestIntentNotice("Your sign-in changed. Refresh this deal before continuing.");
        return;
      }
      setStripeTestCollectionSession(session);
      setStripeTestCollectionConfirmation(false);
      setStripeTestIntentNotice("Secure Staging test checkout is ready.");
    } catch (error) {
      if (!isCurrent()) return;
      if (error instanceof StripeTestPaymentIntentError) {
        setStripeTestIntentNotice(error.code === "not_eligible"
          ? "This signed payment is no longer eligible for a Staging test checkout. Refresh the deal."
          : error.code === "brand_business_verification_required"
            ? "The Brand must complete business verification before paying. No payment was collected."
          : error.code === "brand_payment_permission_required"
            ? "Your Brand role doesn’t have permission to manage campaign spending. Ask a workspace owner to update your access."
          : error.code === "quote_unavailable"
            ? "A verified Staging payment quote isn’t available for this currency yet. No payment was collected."
          : "Staging Test-mode collection is unavailable or could not be verified.");
      } else {
        setStripeTestIntentNotice("The checkout could not be confirmed. Refresh the same payment obligation before retrying.");
      }
    } finally {
      if (isCurrent()) setStripeTestIntentBusy(false);
    }
  }

  function refreshAfterStripeTestSubmission() {
    if (!stripeTestCollectionSession) return;
    const requestedDealId = dealId;
    const requestedUserId = userId;
    const obligationId = stripeTestCollectionSession.obligation_id;
    const sequence = stripeTestIntentSequence.current;
    const isCurrent = () => sequence === stripeTestIntentSequence.current &&
      requestedDealId === dealId && requestedUserId === userId;
    setStripeTestIntentNotice("Stripe received the test payment. Waiting for the verified webhook update…");
    void (async () => {
      const delays = [800, 1400, 2400, 3800];
      for (const delay of delays) {
        await new Promise((resolve) => window.setTimeout(resolve, delay));
        if (!isCurrent()) return;
        const fresh = await refresh();
        if (!isCurrent()) return;
        if (!fresh) continue;
        const confirmedCycle = fresh.nextCycles?.find((cycle) => cycle.obligation_id === obligationId);
        const sameObligationIsVerified = fresh.nextDetails.obligation_id === obligationId &&
          (fresh.nextDetails.funding_status === "received" || fresh.nextDetails.funding_status === "cleared");
        if (confirmedCycle?.cycle_state === "processing" ||
            confirmedCycle?.cycle_state === "paid" || sameObligationIsVerified) {
          setStripeTestCollectionSession(null);
          setStripeTestIntentNotice("Stripe’s verified update is recorded on this deal.");
          return;
        }
      }
      if (isCurrent()) {
        setStripeTestIntentNotice("Stripe received the Test-mode attempt, but Cosign has not verified it yet. Refresh status before trying again.");
      }
    })();
  }

  useEffect(() => {
    if (!stripeTestCollectionSession) return;
    if (!canCollectStripeTestPayment ||
        stripeTestCollectionSession.obligation_id !== details?.obligation_id) {
      setStripeTestCollectionSession(null);
      setStripeTestCollectionConfirmation(false);
    }
  }, [canCollectStripeTestPayment, details?.obligation_id, stripeTestCollectionSession]);

  if (accessDenied) {
    return <section className={styles.panel} aria-label="Deal payment status">
      <h2>Payment</h2>
      <p className={styles.detail} role="status">Payment details are unavailable for this account.</p>
      <button type="button" className={styles.refresh} disabled={loading}
        onClick={() => { void refresh(); }}>Check access</button>
    </section>;
  }

  if (stage === null || !actionableStages.has(stage)) {
    if (!loading && !failed) return role === "creator"
      ? <section className={styles.panel} aria-label="Deal payment status">
        <div className={styles.heading}><div><p className={styles.eyebrow}>Deal payment</p><h2>Payment</h2></div></div>
        <p className={styles.detail}>Payment details will appear when they are available.</p>
      </section>
      : null;
    return <section className={styles.panel} aria-label="Deal payment status">
      <div className={styles.heading}>
        <div><p className={styles.eyebrow}>Deal payment</p><h2>Payment</h2></div>
        <button type="button" className={styles.refresh} onClick={() => { void refresh(); }}
          disabled={loading || busy || stripeTestIntentBusy} aria-label="Refresh deal payment status">Refresh</button>
      </div>
      {loading && <p className={styles.detail} role="status">Checking payment status…</p>}
      {failed && <p className={styles.error} role="alert">Couldn’t load this deal. Refresh to try again.</p>}
      {pending && <div className={styles.actions}>
        <p className={styles.detail}>This update hasn’t been confirmed.</p>
        <button type="button" onClick={() => void perform(pending)} disabled={busy || stripeTestIntentBusy || loading || disputeActionPending}>
          {busy ? "Saving…" : "Retry same update"}
        </button>
      </div>}
    </section>;
  }
  const completionPhase = stage === "in_progress" || stage === completionStage;
  const disputeStage = stage === "brand_dispute";
  const amount = paymentCycles?.length
    ? money(paymentCycles[0].contract_total_amount_minor, paymentCycles[0].currency_code)
    : details && details.amount_minor !== null && details.currency_code !== null
      ? money(details.amount_minor, details.currency_code) : null;

  return <section id={role === "brand" ? "deal-payment" : undefined} className={styles.panel} aria-labelledby={`payment-heading-${dealId}`}>
    <div className={styles.heading}>
      <div><p className={styles.eyebrow}>{completionPhase || disputeStage ? "Deal review" : "Deal payment"}</p>
        <h2 id={`payment-heading-${dealId}`}>{disputeStage ? "Under review" : completionPhase ? "Completion" : "Payment"}</h2></div>
      <button type="button" className={styles.refresh} onClick={() => { void refresh(); }}
        disabled={loading || busy || stripeTestIntentBusy} aria-label="Refresh completion and payment status">Refresh</button>
    </div>
    {loading && <p className={styles.detail} role="status">
      {disputeStage ? "Checking review and payment status…" : completionPhase ? "Checking completion and payment status…" : "Checking payment status…"}
    </p>}
    {failed && <p className={styles.error} role="alert">Couldn’t refresh this deal. Try again before making changes.</p>}
    {amount && <p className={styles.amount}>
      <span>{paymentCycles?.length ? "Signed contract total" : details?.obligation_id ? "Current payment amount" : "Signed amount"}</span>
      <strong>{amount}</strong>
    </p>}
    {details && <p className={styles.detail}>{statusCopy(details, stage, role)}</p>}
    {!loading && details?.obligation_id && !paymentCycles && <p className={styles.notice} role="status">
      The signed payment schedule could not be verified. Refresh payment details to continue.
    </p>}
    {paymentCycles && paymentCycles.length > 0 && <div className={styles.cycles}>
      <div className={styles.cycleHeading}>
        <strong>Signed payment schedule</strong>
        <span>{paymentCycles[0].payment_schedule === "on_completion"
          ? "On completion"
          : paymentCycles[0].payment_schedule === "biweekly"
            ? "Every two weeks"
            : paymentCycles[0].payment_schedule[0].toUpperCase() + paymentCycles[0].payment_schedule.slice(1)}</span>
      </div>
      <ol className={styles.cycleList}>
        {paymentCycles.map((cycle) => <li key={`${cycle.contract_version}:${cycle.installment_sequence}`}>
          <div className={styles.cycleTopline}>
            <strong>Installment {cycle.installment_sequence} of {cycle.installment_count}</strong>
            <span>{cycle.cycle_state === "work_in_progress" ? "Work in progress"
              : cycle.cycle_state === "awaiting_approval" ? "Awaiting Brand approval"
                : cycle.cycle_state === "payment_setup" ? "Payment setup needed"
                  : cycle.cycle_state === "payment_due" ? "Payment due"
                    : cycle.cycle_state === "processing" ? "Processing"
                      : cycle.cycle_state === "paid" ? "Paid"
                        : cycle.cycle_state === "returned" ? "Returned"
                          : cycle.cycle_state === "disputed" ? "Paused during review"
                            : "Scheduled"}</span>
          </div>
          <div className={styles.cycleFacts}>
            <span>{cycle.due_on ? `Due ${new Intl.DateTimeFormat(undefined, {
              dateStyle: "medium", timeZone: "UTC",
            }).format(new Date(`${cycle.due_on}T00:00:00Z`))}` : "After completion approval"}</span>
            <strong>{money(cycle.amount_minor, cycle.currency_code)}</strong>
          </div>
          {cycleWork && <p className={styles.cycleWork}>
            {cycleWork[cycle.installment_sequence - 1].work_titles.join(", ")}
          </p>}
          <span className={styles.cycleWork}>
            {cycle.approved_deliverable_count} of {cycle.deliverable_count} assigned deliverables approved
          </span>
        </li>)}
      </ol>
      {paymentCycles.length > 1 && !cycleWork && <p className={styles.notice} role="status">
        Assigned installment work could not be verified. Refresh payment details to continue.
      </p>}
    </div>}
    {details?.obligation_id && <div className={styles.history}>
      <button type="button" className={styles.historyToggle}
        aria-expanded={historyOpen}
        aria-controls={`payment-history-${dealId}`}
        onClick={() => {
          const opening = !historyOpen;
          setHistoryOpen(opening);
          if (opening && !historyLoaded && !historyLoading) void loadHistoryPage(null, false);
        }}>
        <span>Payment history</span><span aria-hidden="true">{historyOpen ? "Hide" : "View"}</span>
      </button>
      {historyOpen && <div id={`payment-history-${dealId}`} className={styles.historyContent}>
        {historyLoading && historyEvents.length === 0 &&
          <p className={styles.detail} role="status">Loading payment history…</p>}
        {historyFailed && <div className={styles.historyError} role="alert">
          <span>Couldn’t load payment history.</span>
          <button type="button" onClick={() => void loadHistoryPage(historyRetryCursor, historyRetryAppend)}
            disabled={historyLoading}>
            {historyLoading ? "Loading…" : "Retry payment history"}
          </button>
        </div>}
        {historyLoaded && historyEvents.length === 0 && !historyFailed &&
          <p className={styles.detail}>No payment history is available yet.</p>}
        {historyEvents.length > 0 && <ol className={styles.historyList}>
          {historyEvents.map((event) => <li key={event.event_id} className={styles.historyEvent}>
            <strong>{paymentHistoryTitle(event)}</strong>
            <span>Occurred {paymentHistoryDate(event.occurred_at)}</span>
            <span>Recorded {paymentHistoryDate(event.recorded_at)}</span>
          </li>)}
        </ol>}
        {historyLoaded && historyHasMore && <button type="button" className={styles.historyMore}
          onClick={() => void loadHistoryPage(historyCursor, true)}
          disabled={historyLoading || historyCursor === null}>
          {historyLoading ? "Loading…" : "Load earlier updates"}
        </button>}
        {historyLoaded && !historyHasMore && historyEvents.length > 0 &&
          <p className={styles.historyEnd}>End of payment history</p>}
        {historyLoaded && historyEvents.length > 0 && <button type="button" className={styles.historyMore}
          onClick={() => void loadHistoryPage(null, false)} disabled={historyLoading}>
          {historyLoading ? "Refreshing…" : "Refresh history"}
        </button>}
      </div>}
    </div>}
    {details?.reason_code === "unsupported_contract_payment_terms" &&
      <p className={styles.blocker}>A compatible payment rule is not configured for this signed schedule. No provider transfer is recorded here.</p>}
    {notice && <p className={styles.notice} role="status">{notice}</p>}
    {pending && (pending.action === "report_sent" || pending.action === "withdraw_report")
      ? <p className={styles.detail} role="status">A saved legacy transfer update is being checked and won’t be resubmitted.</p>
      : pending && disputeStage ? <p className={styles.detail} role="status">
      This saved update is paused while the deal is under review. Its status will remain visible.
    </p> : pending ? <div className={styles.actions}>
      <p className={styles.detail}>This update hasn’t been confirmed.</p>
      <button type="button" onClick={() => void perform(pending)} disabled={busy || stripeTestIntentBusy || loading || disputeActionPending}>
        {busy ? "Saving…" : "Retry same update"}
      </button>
    </div> : <div className={styles.actions}>
      {role === "creator" && stage === "in_progress" && details &&
        details.reason_code !== "signed_contract_required" &&
        <button type="button" onClick={() => begin("mark_completion", 1)}
          disabled={!creatorCompletionReady || busy || stripeTestIntentBusy || loading || failed || disputeActionPending}>
          {busy ? "Saving…" : "Submit completion for review"}
        </button>}
      {role === "brand" && stage === "creator_marked_complete" &&
        <button type="button" onClick={() => begin("approve_completion", 1)} disabled={busy || stripeTestIntentBusy || loading || failed || disputeActionPending}>
          {busy ? "Saving…" : "Approve completion"}
        </button>}
      {role === "brand" && stage === "payment_due" && details?.can_create_obligation &&
        details.contract_version &&
        <button type="button" onClick={() => begin("create_obligation", details.contract_version!)} disabled={busy || stripeTestIntentBusy || loading || failed}>
          {busy ? "Saving…" : "Record payment obligation"}
        </button>}
      {role === "brand" && stage === "creator_marked_complete" &&
        <p className={styles.detail}>Approval is checked against deliverable history. Supported terms create a payment-due record; no funds move.</p>}
    </div>}
    {disputesReady && <DealCompletionDisputePanel key={`${userId}:${dealId}:${expectedWorkspaceId ?? role}:${disputeNotificationId ?? ""}`}
      dealId={dealId} userId={userId} workspaceId={expectedWorkspaceId} stage={stage}
      notificationId={disputeNotificationId}
      disabled={busy || stripeTestIntentBusy || Boolean(pending)} onPendingChange={setDisputeActionPending}
      onSaved={refresh}/>}
    {canPrepareStripeTestIntent && <div className={styles.testIntent}>
      <p className={styles.detail}>Staging QA only. This prepares an unconfirmed Stripe test record from the signed payment terms. It will not collect money.</p>
      {stripeTestIntentReceipt && <p className={styles.testIntentReceipt} role="status">
        Test mode · {stripeTestIntentReceipt.payment_intent_id} · {stripeTestIntentReceipt.status}
      </p>}
      {stripeTestIntentReceipt && <dl className={styles.testIntentBreakdown} aria-label="Staging payment quote">
        <div><dt>Creator contract amount</dt><dd>{money(stripeTestIntentReceipt.amount_minor, stripeTestIntentReceipt.currency_code)}</dd></div>
        <div><dt>Cosign transaction fee</dt><dd>{money(stripeTestIntentReceipt.cosign_fee_minor, stripeTestIntentReceipt.currency_code)}</dd></div>
        <div><dt>Estimated Stripe processing</dt><dd>{money(stripeTestIntentReceipt.stripe_processing_fee_minor, stripeTestIntentReceipt.currency_code)}</dd></div>
        <div className={styles.testIntentTotal}><dt>Brand total</dt><dd>{money(stripeTestIntentReceipt.brand_total_minor, stripeTestIntentReceipt.currency_code)}</dd></div>
      </dl>}
      {stripeTestIntentNotice && <p className={styles.notice} role="status">{stripeTestIntentNotice}</p>}
      {!stripeTestIntentConfirmation ? <button type="button" className={styles.testIntentButton}
        onClick={() => setStripeTestIntentConfirmation(true)}
        disabled={busy || stripeTestIntentBusy || loading || failed || !!pending}>
        {stripeTestIntentReceipt ? "Check Staging test record" : "Prepare Staging test record"}
      </button> : <div className={styles.testIntentConfirm}>
        <p className={styles.detail}>This creates or reuses one unconfirmed Test-mode record for this signed obligation. No card is attached, no payment is confirmed, and no funds move.</p>
        <div className={styles.testIntentButtons}>
          <button type="button" className={styles.testIntentButton} onClick={() => void prepareStripeTestIntent()}
            disabled={busy || stripeTestIntentBusy || loading || failed || !!pending}>
            {stripeTestIntentBusy ? "Preparing…" : "Confirm and prepare"}
          </button>
          <button type="button" className={styles.testIntentCancel}
            onClick={() => setStripeTestIntentConfirmation(false)} disabled={stripeTestIntentBusy}>
            Cancel
          </button>
        </div>
      </div>}
    </div>}
    {canCollectStripeTestPayment && <div className={styles.testIntent}>
      <p className={styles.detail}>Staging QA only. The saved quote is confirmed in Stripe Test mode; this cannot charge a real card or move live funds.</p>
      {stripeTestIntentNotice && <p className={styles.notice} role="status">{stripeTestIntentNotice}</p>}
      {stripeTestCollectionSession ? <>
        <dl className={styles.testIntentBreakdown} aria-label="Staging payment quote">
          <div><dt>Creator contract amount</dt><dd>{money(stripeTestCollectionSession.amount_minor, stripeTestCollectionSession.currency_code)}</dd></div>
          <div><dt>Cosign transaction fee</dt><dd>{money(stripeTestCollectionSession.cosign_fee_minor, stripeTestCollectionSession.currency_code)}</dd></div>
          <div><dt>Estimated Stripe processing</dt><dd>{money(stripeTestCollectionSession.stripe_processing_fee_minor, stripeTestCollectionSession.currency_code)}</dd></div>
          <div className={styles.testIntentTotal}><dt>Brand total</dt><dd>{money(stripeTestCollectionSession.brand_total_minor, stripeTestCollectionSession.currency_code)}</dd></div>
        </dl>
        <StripeTestPaymentCheckout key={stripeTestCollectionSession.payment_intent_id}
          session={stripeTestCollectionSession}
          disabled={busy || stripeTestIntentBusy || loading || failed || !!pending}
          onSubmitted={refreshAfterStripeTestSubmission} />
        <button type="button" className={styles.testIntentCancel}
          onClick={() => setStripeTestCollectionSession(null)} disabled={stripeTestIntentBusy}>
          Close test form
        </button>
      </> : !stripeTestCollectionConfirmation ? <button type="button" className={styles.testIntentButton}
        onClick={() => setStripeTestCollectionConfirmation(true)}
        disabled={busy || stripeTestIntentBusy || loading || failed || !!pending}>
        Open Staging test checkout
      </button> : <div className={styles.testIntentConfirm}>
        <p className={styles.detail}>This sends the signed amount to Stripe Test mode for QA. Use test card details only; no live funds can move.</p>
        <div className={styles.testIntentButtons}>
          <button type="button" className={styles.testIntentButton} onClick={() => void beginStripeTestCollection()}
            disabled={busy || stripeTestIntentBusy || loading || failed || !!pending}>
            {stripeTestIntentBusy ? "Preparing secure form…" : "Continue to test checkout"}
          </button>
          <button type="button" className={styles.testIntentCancel}
            onClick={() => setStripeTestCollectionConfirmation(false)} disabled={stripeTestIntentBusy}>
            Cancel
          </button>
        </div>
      </div>}
    </div>}
  </section>;
}
