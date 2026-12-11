"use client";

import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import Link from "next/link";
import { CampaignApplicationSession } from "@/lib/campaign-application-session";
import { CampaignApplicationWithdrawalSession } from "@/lib/campaign-application-withdrawal-session";
import { useProductAnalytics } from "@/components/analytics/product-analytics-provider";
import {
  eligibleApplicationAccounts, hasDuplicateApplicationPlatforms,
  missingRequiredAccountPairs, wouldDuplicateApplicationPlatform,
} from "@/lib/campaign-application-eligibility";
import { applicationsOpen } from "@/lib/campaign-intake";
import { creatorAcceptedApplicationAction } from "@/lib/creator-accepted-application-action";
import {
  canRefreshCreatorApplicationStatusNow, matchingCreatorApplicationState,
  shouldRefreshCreatorApplicationStatus,
} from "@/lib/creator-application-status-refresh";
import {
  createCampaignApplicationDraft, restoreCampaignApplicationDraft, restoreCampaignApplicationPitch,
} from "@/lib/campaign-application-draft";
import {
  getApplicationReceipt, getCreatorApplicationStatus,
  submitCampaignApplication, withdrawCampaignApplication, type ApplicationState,
  type CreatorSocialConnection,
} from "@/lib/supabase/applications";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";
import { OwnerSessionMismatchError, runWithOwnerAccess } from "@/lib/supabase/owner-access";
import type { PublicCampaignDetail } from "@/lib/supabase/public-campaign-detail";
import styles from "./campaign-application.module.css";

const platformLabels: Record<CreatorSocialConnection["platform"], string> = {
  tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
  facebook: "Facebook", youtube: "YouTube",
};

function rejectionMessage(cause: unknown): string {
  if (typeof cause === "object" && cause !== null && "code" in cause) {
    switch (cause.code) {
      case "22023": return "The selection does not match the campaign requirements. Check which platforms require two verified accounts in the brief.";
      case "42501": return "Your Creator profile or selected account is not eligible for this campaign.";
      case "55000": return "Applications are closed for this campaign.";
      case "23505": return "An application already exists for this version. Reload this page to check your receipt.";
      case "28000": return "Your session expired. Sign in again before applying.";
    }
  }
  return "The application could not be confirmed. Please try again.";
}

function applicationReceiptCopy(state: ApplicationState): string {
  switch (state) {
    case "submitted": return "The Brand has received it. We’ll update this status when they respond.";
    case "under_review": return "The Brand is reviewing your application.";
    case "accepted": return "The Brand accepted your application. Review the deal terms before work begins.";
    case "passed": return "The Brand didn’t select this application. You can apply to another brief.";
    case "withdrawn_by_creator": return "You withdrew this application. The Brand has been notified.";
    case "campaign_closed": return "The campaign closed before the Brand reviewed your application.";
  }
}

function applicationReceiptTitle(state: ApplicationState | null, isNew: boolean): string {
  if (isNew && (state === null || state === "submitted")) return "Application received";
  switch (state) {
    case "submitted": return "Application sent";
    case "under_review": return "In review";
    case "accepted": return "Accepted";
    case "passed": return "Not selected";
    case "withdrawn_by_creator": return "Withdrawn";
    case "campaign_closed": return "Campaign closed";
    default: return "Application on file";
  }
}

type CampaignApplicationProps = {
  detail: PublicCampaignDetail;
  connections: CreatorSocialConnection[];
  existingReceipt: string | null;
  existingApplicationState: ApplicationState | null;
  userId: string;
  latestBriefHref: string;
  dealsReady: boolean;
  notificationsReady: boolean;
};

export function CampaignApplication(props: CampaignApplicationProps) {
  const key = `${props.userId}:${props.detail.campaign_id}:${props.detail.published_version}`;
  return <CampaignApplicationOwner key={key} {...props} />;
}

function CampaignApplicationOwner(props: CampaignApplicationProps) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [access, setAccess] = useState<"checking" | "ready" | "changed">("checking");
  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      const matches = session?.user.id.toLowerCase() === props.userId.toLowerCase();
      setAccess((current) => current === "changed" ? current : matches ? "ready" : "changed");
    });
    return () => subscription.unsubscribe();
  }, [client, props.userId]);
  if (access === "ready") return <CampaignApplicationInstance {...props} />;
  return <footer className={`campaign-detail__footer ${styles.receipt}`}>
    <p role="status">{access === "checking" ? "Checking your sign-in…"
      : "Your account changed. Reload this brief to continue."}</p>
    {access === "changed" && <button type="button" className={styles.refreshStatus}
      onClick={() => window.location.reload()}>Reload brief</button>}
  </footer>;
}

function CampaignApplicationInstance({
  detail, connections, existingReceipt, existingApplicationState, userId, latestBriefHref,
  dealsReady, notificationsReady,
}: CampaignApplicationProps) {
  const productAnalytics = useProductAnalytics();
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [receipt, setReceipt] = useState(existingReceipt);
  const [receiptState, setReceiptState] = useState<ApplicationState | null>(existingApplicationState);
  const [expanded, setExpanded] = useState(false);
  const [selected, setSelected] = useState<string[]>([]);
  const [pitch, setPitch] = useState("");
  const [draftRestored, setDraftRestored] = useState(false);
  const [draftSaveState, setDraftSaveState] = useState<"idle" | "saved" | "unavailable">("idle");
  const [unavailableDraftSelections, setUnavailableDraftSelections] = useState(0);
  const [busy, setBusy] = useState(false);
  const submissionInFlight = useRef(false);
  const [uncertain, setUncertain] = useState(false);
  const [versionChanged, setVersionChanged] = useState(false);
  const [withdrawalPending, setWithdrawalPending] = useState(false);
  const [confirmWithdrawal, setConfirmWithdrawal] = useState(false);
  const [withdrawalBusy, setWithdrawalBusy] = useState(false);
  const withdrawalInFlight = useRef(false);
  const [withdrawalError, setWithdrawalError] = useState<string | null>(null);
  const [withdrawalNeedsRefresh, setWithdrawalNeedsRefresh] = useState(false);
  const [refreshingStatus, setRefreshingStatus] = useState(false);
  const [statusRefreshMessage, setStatusRefreshMessage] = useState<string | null>(null);
  const statusReadGeneration = useRef(0);
  const pendingRealtimeStatusRefresh = useRef(false);
  const scheduleRealtimeStatusRefresh = useRef<() => void>(() => {});
  const attemptStorageKey = `cosign:campaign-application:${userId}:${detail.campaign_id}:${detail.published_version}`;
  const draftStorageKey = `cosign:campaign-application-draft:${userId}:${detail.campaign_id}:${detail.published_version}`;
  const pitchHandoffKey = `cosign:campaign-application-pitch:${userId}:${detail.campaign_id}`;
  const withdrawalStorageKey = `cosign:campaign-application-withdrawal:${userId}:${detail.campaign_id}:${detail.published_version}`;
  const [error, setError] = useState<string | null>(null);
  const triggerRef = useRef<HTMLButtonElement>(null);
  const headingRef = useRef<HTMLHeadingElement>(null);
  const receiptRef = useRef<HTMLElement>(null);
  const focusReceiptRef = useRef(false);
  const eligibility = useMemo(() => eligibleApplicationAccounts(detail, connections),
    [detail, connections]);
  const session = useMemo(() => {
    return new CampaignApplicationSession(
      (attempt) => runWithOwnerAccess(client, userId, (ownerClient) => submitCampaignApplication(ownerClient, attempt)),
      () => crypto.randomUUID(),
      (attempt) => {
        try {
          if (attempt) window.sessionStorage.setItem(attemptStorageKey, JSON.stringify(attempt));
          else window.sessionStorage.removeItem(attemptStorageKey);
        } catch { /* The exact retry remains available in the current page session. */ }
      },
    );
  }, [attemptStorageKey, client, userId]);
  const withdrawalSession = useMemo(() => {
    return new CampaignApplicationWithdrawalSession(
      (attempt) => runWithOwnerAccess(client, userId, (ownerClient) => withdrawCampaignApplication(ownerClient, attempt)),
      () => crypto.randomUUID(),
      (attempt) => {
        try {
          if (attempt) window.sessionStorage.setItem(withdrawalStorageKey, JSON.stringify(attempt));
          else window.sessionStorage.removeItem(withdrawalStorageKey);
        } catch { /* The exact retry remains available in the current page session. */ }
        setWithdrawalPending(attempt !== null);
      },
    );
  }, [client, userId, withdrawalStorageKey]);
  const statusReadInFlight = useRef(false);
  const eligibleConnectionIds = useMemo(() => eligibility.accounts.map((account) => account.id),
    [eligibility.accounts]);
  const open = applicationsOpen(detail.application_intake, detail.applications_close_at);
  const duplicatePlatforms = hasDuplicateApplicationPlatforms(selected, eligibility.accounts,
    eligibility.requiredTwoAccountPlatforms);
  const missingPairs = missingRequiredAccountPairs(selected, eligibility.accounts,
    eligibility.requiredTwoAccountPlatforms);
  const needsMoreConnections = eligibility.accounts.length > 0 && missingPairs.some((platform) =>
    eligibility.accounts.filter((account) => account.platform === platform).length < 2);
  const canSubmit = open && !versionChanged && eligibility.ruleAvailable &&
    (!eligibility.accountRequired || selected.length > 0) && !duplicatePlatforms
    && missingPairs.length === 0
    && !busy && !uncertain;

  const readApplicationStatus = useCallback(() => runWithOwnerAccess(client, userId, (ownerClient) =>
    getCreatorApplicationStatus(ownerClient, detail.campaign_id, detail.published_version)),
  [client, detail.campaign_id, detail.published_version, userId]);

  const refreshApplicationStatus = useCallback(async (announce: boolean) => {
    if (!receipt || withdrawalBusy || statusReadInFlight.current) return;
    const request = ++statusReadGeneration.current;
    statusReadInFlight.current = true;
    setRefreshingStatus(true);
    if (announce) setStatusRefreshMessage(null);
    try {
      const status = await readApplicationStatus();
      if (request !== statusReadGeneration.current) return;
      const nextState = matchingCreatorApplicationState(receipt, status, receiptState);
      if (!nextState) {
        if (announce || receiptState === null) {
          setStatusRefreshMessage("The current application status couldn’t be confirmed.");
        }
        return;
      }
      const changed = nextState !== receiptState;
      setReceiptState(nextState);
      if (status && withdrawalSession.confirmPendingFromStatus(status)) setWithdrawalError(null);
      if (withdrawalNeedsRefresh) {
        setWithdrawalNeedsRefresh(false);
        setWithdrawalError(null);
      }
      if (announce) setStatusRefreshMessage(changed
        ? "Application status updated." : "Application status is up to date.");
      else if (receiptState === null) setStatusRefreshMessage(null);
    } catch (cause) {
      if (request === statusReadGeneration.current && (announce || receiptState === null)) {
        setStatusRefreshMessage(cause instanceof OwnerSessionMismatchError
          ? "Sign in again to refresh this application."
          : "Application status couldn’t refresh. Try again.");
      }
    } finally {
      if (request === statusReadGeneration.current) {
        statusReadInFlight.current = false;
        setRefreshingStatus(false);
      }
    }
  }, [readApplicationStatus, receipt, receiptState, withdrawalBusy, withdrawalNeedsRefresh, withdrawalSession]);

  useEffect(() => {
    if (!receipt || !shouldRefreshCreatorApplicationStatus(receiptState)) {
      pendingRealtimeStatusRefresh.current = false;
      scheduleRealtimeStatusRefresh.current = () => {};
      return;
    }
    let active = true;
    let ownerSessionValid = false;
    let scheduledRefresh: number | null = null;
    let ownerValidationGeneration = 0;
    let notificationSubscriptionActive = false;
    let unsubscribeNotifications = () => {};

    const flushRefresh = () => {
      scheduledRefresh = null;
      if (!pendingRealtimeStatusRefresh.current || !active) return;
      if (!canRefreshCreatorApplicationStatusNow({
        ownerSessionValid,
        visible: document.visibilityState === "visible",
        hasReceipt: Boolean(receipt),
        state: receiptState,
        applying: busy,
        withdrawing: withdrawalBusy,
        confirmingWithdrawal: confirmWithdrawal,
        statusReadInFlight: statusReadInFlight.current,
      })) return;
      pendingRealtimeStatusRefresh.current = false;
      void refreshApplicationStatus(false);
    };

    const scheduleRefresh = () => {
      if (!active || !ownerSessionValid) return;
      pendingRealtimeStatusRefresh.current = true;
      if (scheduledRefresh !== null) window.clearTimeout(scheduledRefresh);
      scheduledRefresh = window.setTimeout(flushRefresh, 100);
    };

    const startNotifications = () => {
      if (!active || !ownerSessionValid || notificationSubscriptionActive) return;
      notificationSubscriptionActive = true;
      unsubscribeNotifications = subscribeToMyNotificationChanges(
        client, userId, scheduleRefresh, scheduleRefresh, scheduleRefresh,
      );
    };
    const stopNotifications = () => {
      if (!notificationSubscriptionActive) return;
      notificationSubscriptionActive = false;
      unsubscribeNotifications();
      unsubscribeNotifications = () => {};
    };

    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };

    scheduleRealtimeStatusRefresh.current = scheduleRefresh;

    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      ownerValidationGeneration++;
      ownerSessionValid = session?.user.id.toLowerCase() === userId.toLowerCase();
      if (!ownerSessionValid) {
        pendingRealtimeStatusRefresh.current = false;
        if (scheduledRefresh !== null) window.clearTimeout(scheduledRefresh);
        scheduledRefresh = null;
        stopNotifications();
        statusReadGeneration.current++;
        statusReadInFlight.current = false;
        setRefreshingStatus(false);
        setReceiptState(null);
        setStatusRefreshMessage("Sign in again to view this application.");
        return;
      }
      startNotifications();
      setStatusRefreshMessage(null);
      scheduleRefresh();
    });

    const validateOwnerSession = async () => {
      const validation = ++ownerValidationGeneration;
      let matchesOwner: boolean;
      try {
        const { data, error: authError } = await client.auth.getUser();
        if (authError) return;
        matchesOwner = !authError
          && data.user?.id.toLowerCase() === userId.toLowerCase();
      } catch { return; }
      if (!active || validation !== ownerValidationGeneration) return;
      ownerSessionValid = matchesOwner;
      if (ownerSessionValid) {
        startNotifications();
        scheduleRefresh();
      }
      else {
        pendingRealtimeStatusRefresh.current = false;
        setReceiptState(null);
        setStatusRefreshMessage("Sign in again to view this application.");
        stopNotifications();
      }
    };
    void validateOwnerSession();

    const interval = window.setInterval(() => {
      if (ownerSessionValid) scheduleRefresh();
      else void validateOwnerSession();
    }, 60_000);
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    window.addEventListener("online", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      window.clearInterval(interval);
      if (scheduledRefresh !== null) window.clearTimeout(scheduledRefresh);
      subscription.unsubscribe();
      stopNotifications();
      if (scheduleRealtimeStatusRefresh.current === scheduleRefresh) {
        scheduleRealtimeStatusRefresh.current = () => {};
      }
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      window.removeEventListener("online", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [busy, client, confirmWithdrawal, receipt, receiptState, refreshApplicationStatus,
    userId, withdrawalBusy]);

  useEffect(() => {
    if (pendingRealtimeStatusRefresh.current && !busy && !withdrawalBusy
        && !confirmWithdrawal && !refreshingStatus && !statusReadInFlight.current) {
      scheduleRealtimeStatusRefresh.current();
    }
  }, [busy, confirmWithdrawal, refreshingStatus, withdrawalBusy]);

  useEffect(() => {
    if (expanded) headingRef.current?.focus();
  }, [expanded]);

  useEffect(() => {
    if (existingReceipt) {
      try {
        window.sessionStorage.removeItem(attemptStorageKey);
        window.sessionStorage.removeItem(draftStorageKey);
        window.sessionStorage.removeItem(pitchHandoffKey);
      } catch { /* Receipt is already confirmed. */ }
      return;
    }
    try {
      const saved = window.sessionStorage.getItem(attemptStorageKey);
      if (saved) {
        const attempt: unknown = JSON.parse(saved);
        if (session.restorePending(attempt, detail.campaign_id, detail.published_version)) {
          const restored = attempt as {
            selectedConnectionIds: string[]; pitch: string | null;
          };
          setSelected(restored.selectedConnectionIds);
          setPitch(restored.pitch ?? "");
          setUncertain(true);
          setExpanded(true);
          window.sessionStorage.removeItem(draftStorageKey);
          return;
        }
        // Effects may run again after the exact attempt has already been
        // restored in memory (for example, Strict Mode or refreshed account
        // eligibility). Keep the persisted retry until the request resolves.
        if (session.hasPendingResult) return;
        window.sessionStorage.removeItem(attemptStorageKey);
      }
    } catch {
      try {
        window.sessionStorage.removeItem(attemptStorageKey);
        window.sessionStorage.removeItem(draftStorageKey);
      } catch { /* Storage may be unavailable. */ }
      return;
    }
    try {
      if (!open) {
        window.sessionStorage.removeItem(draftStorageKey);
        return;
      }
      const savedDraft = window.sessionStorage.getItem(draftStorageKey);
      let draft = savedDraft ? restoreCampaignApplicationDraft(JSON.parse(savedDraft),
        detail.campaign_id, detail.published_version, eligibleConnectionIds) : null;
      if (!draft) {
        const handoff = window.sessionStorage.getItem(pitchHandoffKey);
        const carriedPitch = handoff ? restoreCampaignApplicationPitch(JSON.parse(handoff),
          detail.campaign_id, detail.published_version) : null;
        if (!carriedPitch) {
          if (savedDraft) window.sessionStorage.removeItem(draftStorageKey);
          return;
        }
        draft = { pitch: carriedPitch, selectedConnectionIds: [], unavailableSelectionCount: 0 };
        window.sessionStorage.setItem(draftStorageKey, JSON.stringify(createCampaignApplicationDraft(
          detail.campaign_id, detail.published_version, [], carriedPitch,
        )));
      }
      window.sessionStorage.removeItem(pitchHandoffKey);
      setSelected(draft.selectedConnectionIds);
      setPitch(draft.pitch);
      setDraftRestored(true);
      setDraftSaveState("saved");
      setUnavailableDraftSelections(draft.unavailableSelectionCount);
      setExpanded(true);
    } catch {
      try { window.sessionStorage.removeItem(draftStorageKey); } catch { /* Storage may be unavailable. */ }
    }
  }, [attemptStorageKey, detail.campaign_id, detail.published_version, draftStorageKey,
    eligibleConnectionIds, existingReceipt, open, pitchHandoffKey, session]);

  useEffect(() => {
    if (!receipt || (receiptState !== "submitted" && receiptState !== "under_review")) {
      try { window.sessionStorage.removeItem(withdrawalStorageKey); }
      catch { /* The confirmed receipt already makes an old retry irrelevant. */ }
      setWithdrawalPending(false);
      return;
    }
    try {
      const saved = window.sessionStorage.getItem(withdrawalStorageKey);
      if (!saved) return;
      if (withdrawalSession.restorePending(JSON.parse(saved), receipt, detail.published_version)) {
        setWithdrawalPending(true);
      } else if (!withdrawalSession.hasPendingResult) {
        window.sessionStorage.removeItem(withdrawalStorageKey);
      }
    } catch {
      try { window.sessionStorage.removeItem(withdrawalStorageKey); }
      catch { /* Storage may be unavailable. */ }
    }
  }, [detail.published_version, receipt, receiptState, withdrawalSession, withdrawalStorageKey]);

  useEffect(() => {
    if (receipt && focusReceiptRef.current) {
      receiptRef.current?.focus();
      focusReceiptRef.current = false;
    }
  }, [receipt]);

  function closeForm() {
    setExpanded(false);
    if (!uncertain) setError(null);
    requestAnimationFrame(() => triggerRef.current?.focus());
  }

  function storeDraft(nextSelected: string[], nextPitch: string) {
    try {
      if (nextSelected.length === 0 && !nextPitch) {
        window.sessionStorage.removeItem(draftStorageKey);
        setDraftSaveState("idle");
      } else {
        window.sessionStorage.setItem(draftStorageKey, JSON.stringify(
          createCampaignApplicationDraft(detail.campaign_id, detail.published_version,
            nextSelected, nextPitch),
        ));
        setDraftSaveState("saved");
      }
    } catch {
      setDraftSaveState(nextSelected.length > 0 || Boolean(nextPitch) ? "unavailable" : "idle");
    }
  }

  function toggleAccount(id: string) {
    if (!selected.includes(id)
        && wouldDuplicateApplicationPlatform(selected, id, eligibility.accounts,
          eligibility.requiredTwoAccountPlatforms)) {
      setError("This brief allows only the required number of accounts for that platform.");
      return;
    }
    if (!selected.includes(id) && selected.length >= 10) {
      setError("Choose up to ten accounts.");
      return;
    }
    const nextSelected = selected.includes(id)
      ? selected.filter((candidate) => candidate !== id)
      : [...selected, id];
    setSelected(nextSelected);
    storeDraft(nextSelected, pitch);
    setDraftRestored(false);
    setUnavailableDraftSelections(0);
    setError(null);
  }

  function showApplicationReceipt(applicationId: string) {
    // A submission confirms the application ID. The status reader resolves
    // what happened afterward before the receipt offers any next action.
    focusReceiptRef.current = true;
    setReceipt(applicationId);
    setReceiptState(null);
    try { window.sessionStorage.removeItem(draftStorageKey); } catch { /* Receipt is confirmed. */ }
    setUncertain(false);
    setExpanded(false);
  }

  async function send(retry: boolean) {
    if (busy || submissionInFlight.current || (!retry && !canSubmit)) return;
    if (!retry && !applicationsOpen(detail.application_intake, detail.applications_close_at)) {
      setError("Applications have closed. Return to Board for current opportunities.");
      return;
    }
    submissionInFlight.current = true;
    setBusy(true);
    setError(null);
    try {
      const applicationId = retry ? await session.retryPending() : await session.submit({
        campaignId: detail.campaign_id,
        expectedPublishedVersion: detail.published_version,
        selectedConnectionIds: selected,
        pitch: pitch.trim() || null,
      });
      productAnalytics?.track("campaign_application_submitted");
      showApplicationReceipt(applicationId);
    } catch (cause) {
      const code = typeof cause === "object" && cause !== null && "code" in cause
        ? cause.code : null;
      if (!session.hasPendingResult && code === "23505") {
        try {
          const savedReceipt = await runWithOwnerAccess(client, userId, (ownerClient) =>
            getApplicationReceipt(ownerClient, detail.campaign_id, detail.published_version));
          if (savedReceipt) {
            showApplicationReceipt(savedReceipt);
            return;
          }
        } catch {
          // Keep the original conflict message; refreshing can confirm the saved receipt.
        }
      }
      const pending = session.hasPendingResult;
      setUncertain(pending);
      if (!pending && code === "P0001") {
        storeDraft(selected, pitch);
        if (pitch) {
          try {
            window.sessionStorage.setItem(pitchHandoffKey, JSON.stringify(createCampaignApplicationDraft(
              detail.campaign_id, detail.published_version, [], pitch,
            )));
          } catch { /* The Creator can still copy the pitch from this form. */ }
        }
        setVersionChanged(true);
        return;
      }
      setError(pending
        ? "The submission result is uncertain. Retry the original application to confirm it."
        : rejectionMessage(cause));
    } finally {
      submissionInFlight.current = false;
      setBusy(false);
    }
  }

  function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    void send(false);
  }

  async function startWithdrawal() {
    if (!receipt || withdrawalBusy || withdrawalInFlight.current || withdrawalNeedsRefresh) return;
    if (!withdrawalPending && !confirmWithdrawal) {
      setConfirmWithdrawal(true);
      setWithdrawalError(null);
      return;
    }
    if (!withdrawalPending && receiptState !== "submitted" && receiptState !== "under_review") return;
    withdrawalInFlight.current = true;
    statusReadGeneration.current++;
    statusReadInFlight.current = false;
    setRefreshingStatus(false);
    setWithdrawalBusy(true);
    setWithdrawalError(null);
    try {
      const state = withdrawalPending
        ? await withdrawalSession.retryPending()
        : await withdrawalSession.withdraw({
          applicationId: receipt,
          campaignVersion: detail.published_version,
          expectedState: receiptState as "submitted" | "under_review",
        });
      setReceiptState(state);
      setConfirmWithdrawal(false);
      setWithdrawalPending(false);
    } catch (cause) {
      const code = typeof cause === "object" && cause !== null && "code" in cause
        ? cause.code : null;
      const hasRetry = withdrawalSession.hasPendingResult;
      setWithdrawalPending(hasRetry);
      setConfirmWithdrawal(false);
      let nextState: ApplicationState | null = null;
      if (hasRetry || code === "P0001") {
        try {
          const status = await readApplicationStatus();
          nextState = matchingCreatorApplicationState(receipt, status, receiptState);
          if (nextState) setReceiptState(nextState);
          if (status && withdrawalSession.confirmPendingFromStatus(status)) return;
        } catch { /* Keep the last confirmed state and the exact pending attempt. */ }
      }
      if (hasRetry) {
        setWithdrawalError(nextState && !shouldRefreshCreatorApplicationStatus(nextState)
          ? "This application can no longer be withdrawn."
          : "We couldn’t confirm the withdrawal. Retry it to check the original request.");
      } else if (code === "P0001") {
        if (nextState !== "withdrawn_by_creator") {
          setWithdrawalNeedsRefresh(nextState === null);
          setWithdrawalError(nextState
            ? "The application changed before it could be withdrawn. Its current status has been refreshed."
            : "The application changed before it could be withdrawn. Refresh status before trying again.");
        }
      } else if (code === "42501") {
        setWithdrawalError("This application can no longer be withdrawn from this account.");
      } else if (code === "28000") {
        setWithdrawalError("Your session expired. Sign in again before withdrawing.");
      } else {
        setWithdrawalError("The withdrawal could not be confirmed. Refresh the application status and try again.");
      }
    } finally {
      withdrawalInFlight.current = false;
      setWithdrawalBusy(false);
    }
  }

  if (receipt) return <footer className={`campaign-detail__footer ${styles.receipt}`}>
    <div className={styles.receiptMessage} role="status" aria-live="polite" aria-atomic="true">
      <strong className={styles.receiptTitle} ref={receiptRef} tabIndex={-1}>
        {applicationReceiptTitle(receiptState, !existingReceipt)}
      </strong>
      {receiptState && <p className={styles.receiptCopy}>{applicationReceiptCopy(receiptState)}</p>}
    </div>
    <div className={styles.receiptActions}>
      <button type="button" className={styles.refreshStatus}
        disabled={refreshingStatus || withdrawalBusy}
        onClick={() => void refreshApplicationStatus(true)}>
        {refreshingStatus ? "Refreshing status…" : "Refresh status"}
      </button>
      {receiptState === "accepted" && dealsReady && <Link href={creatorAcceptedApplicationAction.href}>
        {creatorAcceptedApplicationAction.label}
      </Link>}
      {notificationsReady && (receiptState === "submitted" || receiptState === "under_review")
        && <Link href="/notifications">Notifications</Link>}
      <Link href="/board">Browse campaigns</Link>
    </div>
    {statusRefreshMessage && <p className={styles.statusRefreshMessage} role="status" aria-live="polite">
      {statusRefreshMessage}
    </p>}
    {(receiptState === "submitted" || receiptState === "under_review") && <div className={styles.withdrawal}>
      {withdrawalPending ? <button type="button" disabled={withdrawalBusy}
        onClick={() => void startWithdrawal()}>
        {withdrawalBusy ? "Checking withdrawal…" : "Retry withdrawal"}
      </button> : confirmWithdrawal ? <>
        <p>Withdraw this application? The Brand will be notified, and you won’t be considered for this campaign.</p>
        <div className={styles.withdrawalChoices}>
          <button type="button" disabled={withdrawalBusy}
            onClick={() => void startWithdrawal()}>
            {withdrawalBusy ? "Withdrawing…" : "Confirm withdrawal"}
          </button>
          <button type="button" disabled={withdrawalBusy}
            onClick={() => { setConfirmWithdrawal(false); setWithdrawalError(null); }}>
            Keep application
          </button>
        </div>
      </> : <button type="button" disabled={withdrawalBusy || withdrawalNeedsRefresh}
        onClick={() => void startWithdrawal()}>Withdraw application</button>}
    </div>}
    {withdrawalError && <p className={styles.statusRefreshMessage} role="alert">{withdrawalError}</p>}
  </footer>;

  return <footer className="campaign-detail__footer">
    {versionChanged && <div className={styles.versionNotice} role="alert">
      <p>This campaign changed. Review the updated brief before applying.</p>
      <a href={latestBriefHref}>Review updated brief</a>
    </div>}
    {!expanded && !versionChanged && <button ref={triggerRef} type="button" disabled={!open}
      onClick={() => { setError(null); setExpanded(true); }}>Apply to campaign</button>}
    {!open && <p className={styles.closedCopy}>Applications are closed or paused for this campaign.</p>}
    {expanded && <form className={styles.form} onSubmit={onSubmit}>
      <div className={styles.formHeader}>
        <h2 ref={headingRef} tabIndex={-1}>Your application</h2>
        <button className={styles.closeButton} type="button" disabled={busy}
          onClick={closeForm} aria-label="Close application form">×</button>
      </div>
      {!eligibility.ruleAvailable && <p className={styles.notice} role="alert">
        The account requirement is not supported yet. This campaign cannot accept an application from this account setup.
      </p>}
      {eligibility.ruleAvailable && <fieldset className={styles.accountFieldset} disabled={busy || uncertain || versionChanged}>
        <legend>{eligibility.accountRequired ? "Required verified accounts" : "Verified accounts"}</legend>
        <p className={styles.fieldHelp}>{eligibility.accountRequired
          ? "Select the accounts listed in the brief."
          : "Optional. You can apply without a connected account."}</p>
        {eligibility.requiredTwoAccountPlatforms.length > 0 && <div className={styles.pairList}>
          {eligibility.requiredTwoAccountPlatforms.map((platform) => {
            const count = selected.filter((id) => eligibility.accounts.find((account) => account.id === id)?.platform === platform).length;
            return <p key={platform}>
              <span>{platformLabels[platform]}</span>
              <span className={count === 2 ? styles.pairComplete : undefined}>{count} of 2 selected</span>
            </p>;
          })}
        </div>}
        {eligibility.accounts.map((connection) => <label key={connection.id} className={styles.account}>
          <input type="checkbox" checked={selected.includes(connection.id)}
            disabled={!selected.includes(connection.id)
              && wouldDuplicateApplicationPlatform(selected, connection.id, eligibility.accounts,
                eligibility.requiredTwoAccountPlatforms)}
            onChange={() => toggleAccount(connection.id)} />
          <span className={styles.accountIdentity}>
            <strong>{platformLabels[connection.platform]}</strong>
            {connection.display_handle && <small>{connection.display_handle}</small>}
          </span>
        </label>)}
        {eligibility.accounts.length === 0 && <div className={styles.emptyAccounts}>
          <p>{eligibility.accountRequired
            ? "No provider-verified accounts are available for this brief."
            : "No verified accounts are connected. You can still apply."}</p>
          {eligibility.accountRequired && <Link href="/app/creator/profile/accounts">Review connected accounts</Link>}
        </div>}
      </fieldset>}
      <label className={styles.pitch}>
        <span>Pitch <small>Optional</small></span>
        <textarea value={pitch} maxLength={1500} rows={4} disabled={busy || uncertain}
          readOnly={versionChanged}
          onChange={(event) => {
            const nextPitch = event.target.value;
            setPitch(nextPitch);
            storeDraft(selected, nextPitch);
            setDraftRestored(false);
          }}
          placeholder="Introduce your approach or relevant experience." />
        <small className={styles.characterCount}>{pitch.length}/1500</small>
      </label>
      {draftRestored && <p className={styles.draftNotice} role="status">Draft restored. Changes save in this tab.</p>}
      {!draftRestored && draftSaveState === "saved" && <p className={styles.draftNotice} role="status">Draft saved in this tab.</p>}
      {draftSaveState === "unavailable" && <p className={styles.notice} role="status">
        Changes won’t be saved if you leave this page.
      </p>}
      {unavailableDraftSelections > 0 && <p className={styles.validation} role="status">
        {unavailableDraftSelections === 1 ? "One saved account is no longer available." : "Some saved accounts are no longer available."} Review your selection.
      </p>}
      {eligibility.accountRequired && selected.length === 0 && missingPairs.length === 0
        && eligibility.ruleAvailable && <p className={styles.validation} role="status">
          Select a verified account to continue.
        </p>}
      {missingPairs.length > 0 && <p className={styles.validation} role="status">
        Select two verified {missingPairs.length === 1 ? `${platformLabels[missingPairs[0]]} accounts`
          : "accounts on each required platform"} to continue.
        {needsMoreConnections && <> <Link href="/app/creator/profile/accounts">Review connected accounts</Link></>}
      </p>}
      {error && <p className={styles.notice} role="alert">{error}</p>}
      {uncertain ? <button className={styles.submit} type="button" disabled={busy}
        onClick={() => void send(true)}>
        {busy ? "Checking submission…" : "Confirm submission"}
      </button> : <button className={styles.submit} type="submit" disabled={!canSubmit}>
        {busy ? "Submitting…" : "Submit application"}
      </button>}
    </form>}
  </footer>;
}
