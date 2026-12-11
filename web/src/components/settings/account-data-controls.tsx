"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { createAccountLifecycleRequestGuard } from "@/lib/account-lifecycle-request-guard.mjs";
import {
  runAccountLifecycleRequest, verifyAccountLifecycleOwner, type AccountLifecycleAction,
} from "@/lib/supabase/account-lifecycle";
import { OwnerSessionMismatchError } from "@/lib/supabase/owner-access";
import {
  clearAccountLifecycleRequestId,
  clearAccountLifecycleRequestIds,
  getOrCreateAccountLifecycleRequestId,
  hasPendingAccountLifecycleRequestId,
} from "@/lib/account-lifecycle-request-id.mjs";
import styles from "./account-data-controls.module.css";

type DeletionRequestStatus =
  | "requested" | "confirmed_pending_review" | "scheduled"
  | "processing" | "completed" | "cancelled";

type RequestRecord = {
  request_id: string;
  status: DeletionRequestStatus;
  requested_at: string;
  confirmed_at: string | null;
  scheduled_at?: string | null;
  cancellation_deadline_at?: string | null;
  deletion_started_at?: string | null;
  completed_at?: string | null;
  cancelled_at: string | null;
};

type OutstandingCheck = { gate: string; label: string };
type DeletionPreflight = {
  workspace_ownership_transfer_count: number;
  active_deal_count: number;
  unresolved_payment_count: number;
  open_safety_case_count: number;
  connected_social_account_count?: number;
  unresolved_support_ticket_count?: number;
  open_wallet_withdrawal_count?: number;
  eligible: boolean;
};
type LifecycleStatus = {
  request: RequestRecord | null;
  deletion_execution_enabled: boolean;
  review_required: boolean;
  outstanding_checks: OutstandingCheck[];
  preflight?: DeletionPreflight | null;
};
type LifecycleAction = AccountLifecycleAction;
type StatusRead = "manual" | "foreground" | "receipt";
type RequestIdentity = Pick<RequestRecord, "request_id" | "status">;
type AccountFeedback = { text: string; request?: RequestIdentity };

const CONFIRMATION_PHRASE = "DELETE MY COSIGN ACCOUNT";
const ACCOUNT_CHANGED = "Your signed-in account changed. Reload this page to manage the current account.";
const REVIEW_CONFIRMED = "Your request is confirmed and queued for review. Your account stays active, and you can cancel while it is under review. No deletion date has been set.";
const deletionRequestStatuses = new Set<DeletionRequestStatus>([
  "requested", "confirmed_pending_review", "scheduled", "processing", "completed", "cancelled",
]);

function isOptionalDate(value: unknown): value is string | null | undefined {
  return value === undefined || value === null
    || (typeof value === "string" && Number.isFinite(Date.parse(value)));
}

function isRequestRecord(value: unknown): value is RequestRecord {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const candidate = value as Partial<RequestRecord>;
  return typeof candidate.request_id === "string"
    && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(candidate.request_id)
    && typeof candidate.status === "string"
    && deletionRequestStatuses.has(candidate.status as DeletionRequestStatus)
    && typeof candidate.requested_at === "string"
    && Number.isFinite(Date.parse(candidate.requested_at))
    && (candidate.confirmed_at === null
      || (typeof candidate.confirmed_at === "string" && Number.isFinite(Date.parse(candidate.confirmed_at))))
    && (candidate.cancelled_at === null
      || (typeof candidate.cancelled_at === "string" && Number.isFinite(Date.parse(candidate.cancelled_at))))
    && isOptionalDate(candidate.scheduled_at)
    && isOptionalDate(candidate.cancellation_deadline_at)
    && isOptionalDate(candidate.deletion_started_at)
    && isOptionalDate(candidate.completed_at);
}

function isLifecycleStatus(value: unknown): value is LifecycleStatus {
  if (!value || typeof value !== "object") return false;
  const candidate = value as Partial<LifecycleStatus>;
  return (candidate.request === null || isRequestRecord(candidate.request))
    && typeof candidate.deletion_execution_enabled === "boolean"
    && typeof candidate.review_required === "boolean"
    && Array.isArray(candidate.outstanding_checks)
    && candidate.outstanding_checks.every((check) => !!check && typeof check === "object"
      && typeof (check as OutstandingCheck).gate === "string"
      && typeof (check as OutstandingCheck).label === "string")
    && (candidate.preflight === undefined || candidate.preflight === null
      || isDeletionPreflight(candidate.preflight));
}

function isDeletionPreflight(value: unknown): value is DeletionPreflight {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const candidate = value as Partial<DeletionPreflight>;
  const counts = [
    candidate.workspace_ownership_transfer_count,
    candidate.active_deal_count,
    candidate.unresolved_payment_count,
    candidate.open_safety_case_count,
    candidate.connected_social_account_count,
    candidate.unresolved_support_ticket_count,
    candidate.open_wallet_withdrawal_count,
  ];
  return counts.slice(0, 4).every((count) => Number.isInteger(count) && (count as number) >= 0)
    && counts.slice(4).every((count) => count === undefined || count === null
      || (Number.isInteger(count) && count >= 0))
    && typeof candidate.eligible === "boolean";
}

function deletionPreflightReasons(preflight: DeletionPreflight | null | undefined): string[] {
  if (!preflight) return [];
  const reasons: string[] = [];
  if (preflight.workspace_ownership_transfer_count > 0) {
    reasons.push(countDescription(
      preflight.workspace_ownership_transfer_count,
      "Brand workspace needs an ownership transfer",
      "Brand workspaces need ownership transfers",
    ));
  }
  if (preflight.active_deal_count > 0) {
    reasons.push(countDescription(
      preflight.active_deal_count,
      "active deal needs to be completed",
      "active deals need to be completed",
    ));
  }
  if (preflight.unresolved_payment_count > 0) {
    reasons.push(countDescription(
      preflight.unresolved_payment_count,
      "payment obligation needs to be resolved",
      "payment obligations need to be resolved",
    ));
  }
  if (preflight.open_safety_case_count > 0) {
    reasons.push(countDescription(
      preflight.open_safety_case_count,
      "safety case needs to be resolved",
      "safety cases need to be resolved",
    ));
  }
  const connectedAccounts = preflight.connected_social_account_count ?? 0;
  if (connectedAccounts > 0) {
    reasons.push(countDescription(
      connectedAccounts,
      "connected social account needs to be disconnected",
      "connected social accounts need to be disconnected",
    ));
  }
  const supportTickets = preflight.unresolved_support_ticket_count ?? 0;
  if (supportTickets > 0) {
    reasons.push(countDescription(
      supportTickets,
      "support request needs to be resolved",
      "support requests need to be resolved",
    ));
  }
  const openWithdrawals = preflight.open_wallet_withdrawal_count ?? 0;
  if (openWithdrawals > 0) {
    reasons.push(countDescription(
      openWithdrawals,
      "wallet withdrawal needs to be cancelled or resolved",
      "wallet withdrawals need to be cancelled or resolved",
    ));
  }
  return reasons;
}

function countDescription(count: number, singular: string, plural: string): string {
  return `${count} ${count === 1 ? singular : plural}`;
}

function isDeletionRequestStatus(
  value: unknown, requestId: string, expectedStatus: RequestRecord["status"],
): value is LifecycleStatus {
  return isLifecycleStatus(value)
    && value.request?.request_id === requestId
    && value.request.status === expectedStatus;
}

function sameRequest(left: RequestIdentity | null, right: RequestIdentity | null): boolean {
  return left?.request_id === right?.request_id && left?.status === right?.status;
}

function safeRequestStatus(status: DeletionRequestStatus): string {
  if (status === "confirmed_pending_review") return "Confirmed · awaiting review";
  if (status === "requested") return "Request started · confirmation needed";
  if (status === "scheduled") return "Deletion scheduled";
  if (status === "processing") return "Deletion in progress";
  if (status === "completed") return "Deletion complete";
  if (status === "cancelled") return "Request cancelled";
  return "Request received";
}

function formattedDate(value: string | null | undefined): string | null {
  if (!value) return null;
  const date = new Date(value);
  return Number.isFinite(date.getTime()) ? date.toLocaleString() : null;
}

function fileName(date = new Date()) {
  return `cosign-account-export-${date.toISOString().slice(0, 10)}.json`;
}

function DownloadIcon() {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8"
    strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M12 3v12m0 0 4-4m-4 4-4-4M5 18v3h14v-3"/>
  </svg>;
}

function DeleteIcon() {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8"
    strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <path d="M4 7h16M9 7V4h6v3m3 0-.8 13H6.8L6 7m4 4v5m4-5v5"/>
  </svg>;
}

function RequestStatusIcon({ cancelled }: { cancelled: boolean }) {
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8"
    strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
    <circle cx="12" cy="12" r="9"/>
    {cancelled ? <path d="m9 9 6 6m0-6-6 6"/> : <path d="M12 7v5l3 2"/>}
  </svg>;
}

function lifecycleSessionStorage(): Storage | null {
  try { return typeof window === "undefined" ? null : window.sessionStorage; }
  catch { return null; }
}

export function AccountDataControls({ expectedUserId, available, ownershipTeams = [] }: {
  expectedUserId: string;
  available: boolean;
  ownershipTeams?: { id: string; name: string }[];
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [status, setStatus] = useState<LifecycleStatus | null>(null);
  const [loading, setLoading] = useState(available);
  const [busy, setBusy] = useState<LifecycleAction | null>(null);
  const [confirmation, setConfirmation] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [statusError, setStatusError] = useState<string | null>(null);
  const [message, setMessage] = useState<AccountFeedback | null>(null);
  const [exportRetryAvailable, setExportRetryAvailable] = useState(false);
  const [preparedExport, setPreparedExport] = useState<{ blob: Blob; name: string } | null>(null);
  const [savingExport, setSavingExport] = useState(false);
  const saveInFlight = useRef(false);
  const exportUrls = useRef(new Set<string>());
  const lifecycleGuard = useMemo(() => createAccountLifecycleRequestGuard(), []);
  const accountCurrent = useRef(true);
  const latestRequest = useRef<RequestIdentity | null>(null);
  const statusInFlight = useRef<number | null>(null);
  const actionInFlight = useRef<symbol | null>(null);
  const foregroundRefreshPending = useRef(false);

  const revokeExportUrls = useCallback(() => {
    for (const url of exportUrls.current) URL.revokeObjectURL(url);
    exportUrls.current.clear();
  }, []);

  const clearExportDownload = useCallback(() => {
    revokeExportUrls();
    setPreparedExport(null);
  }, [revokeExportUrls]);

  const invalidateAccount = useCallback(() => {
    lifecycleGuard.invalidateIdentity();
    accountCurrent.current = false;
    latestRequest.current = null;
    statusInFlight.current = null;
    actionInFlight.current = null;
    foregroundRefreshPending.current = false;
    saveInFlight.current = false;
    setSavingExport(false);
    setStatus(null);
    setConfirmation("");
    setMessage(null);
    clearExportDownload();
    clearAccountLifecycleRequestIds(lifecycleSessionStorage(), expectedUserId);
    setExportRetryAvailable(false);
    setLoading(false);
    setBusy(null);
    setError(null);
    setStatusError(ACCOUNT_CHANGED);
  }, [clearExportDownload, expectedUserId, lifecycleGuard]);

  const invoke = useCallback((action: LifecycleAction, requestId?: string, phrase?: string) =>
    runAccountLifecycleRequest(client, expectedUserId, action, requestId, phrase),
  [client, expectedUserId]);

  const applyStatus = useCallback((data: LifecycleStatus) => {
    if (!sameRequest(latestRequest.current, data.request)) {
      setConfirmation("");
      setMessage((current) => current?.request && !sameRequest(current.request, data.request) ? null : current);
    }
    latestRequest.current = data.request;
    if (data.request) {
      clearAccountLifecycleRequestId(lifecycleSessionStorage(), expectedUserId, "request-deletion", data.request.request_id);
    }
    setStatus(data);
  }, [expectedUserId]);

  const refresh = useCallback(async function readStatus(mode: StatusRead = "manual"): Promise<LifecycleStatus | null> {
    if (!available || !accountCurrent.current) return null;
    if (mode === "foreground") {
      if (document.visibilityState !== "visible" || navigator.onLine === false) return null;
      if (actionInFlight.current || statusInFlight.current !== null) {
        foregroundRefreshPending.current = true;
        return null;
      }
    }
    foregroundRefreshPending.current = false;
    const identityGeneration = lifecycleGuard.captureIdentity();
    const statusGeneration = lifecycleGuard.beginStatusRequest();
    statusInFlight.current = statusGeneration;
    if (mode === "manual") {
      setLoading(true);
      setError(null);
      setStatusError(null);
    }
    try {
      const data = await invoke("deletion-status");
      if (!isLifecycleStatus(data)) throw new Error("Account request status is temporarily unavailable.");
      if (!lifecycleGuard.isCurrentIdentity(identityGeneration)
        || !lifecycleGuard.isLatestStatusRequest(statusGeneration)) return null;
      applyStatus(data);
      setStatusError(null);
      return data;
    } catch (cause) {
      if (!lifecycleGuard.isCurrentIdentity(identityGeneration)
        || !lifecycleGuard.isLatestStatusRequest(statusGeneration)) return null;
      if (cause instanceof OwnerSessionMismatchError) {
        invalidateAccount();
      } else if (mode === "manual") {
        setStatusError(cause instanceof Error ? cause.message : "Account request status is temporarily unavailable.");
      }
      return null;
    } finally {
      if (lifecycleGuard.isCurrentIdentity(identityGeneration)
        && lifecycleGuard.isLatestStatusRequest(statusGeneration)) {
        statusInFlight.current = null;
        if (mode === "manual") setLoading(false);
        if (foregroundRefreshPending.current && !actionInFlight.current) void readStatus("foreground");
      }
    }
  }, [applyStatus, available, invalidateAccount, invoke, lifecycleGuard]);

  useEffect(() => {
    clearExportDownload();
    if (available) {
      setExportRetryAvailable(hasPendingAccountLifecycleRequestId(
        lifecycleSessionStorage(), expectedUserId, "export",
      ));
      void refresh();
    } else {
      setStatus(null);
      setLoading(false);
      setError(null);
      setStatusError(null);
    }
  }, [available, expectedUserId, refresh, clearExportDownload]);

  useEffect(() => revokeExportUrls, [revokeExportUrls]);

  useEffect(() => {
    if (!available) return;
    const { data: listener } = client.auth.onAuthStateChange((_event, session) => {
      if (session?.user.id.toLowerCase() === expectedUserId.toLowerCase()) {
        const recovered = !accountCurrent.current;
        accountCurrent.current = true;
        if (recovered) void refresh("foreground");
        return;
      }
      invalidateAccount();
    });
    return () => {
      lifecycleGuard.invalidateIdentity();
      listener.subscription.unsubscribe();
    };
  }, [available, client, expectedUserId, invalidateAccount, lifecycleGuard, refresh]);

  useEffect(() => {
    if (!available) return;
    const checkCurrentRequest = () => { void refresh("foreground"); };
    window.addEventListener("focus", checkCurrentRequest);
    window.addEventListener("pageshow", checkCurrentRequest);
    window.addEventListener("online", checkCurrentRequest);
    document.addEventListener("visibilitychange", checkCurrentRequest);
    return () => {
      window.removeEventListener("focus", checkCurrentRequest);
      window.removeEventListener("pageshow", checkCurrentRequest);
      window.removeEventListener("online", checkCurrentRequest);
      document.removeEventListener("visibilitychange", checkCurrentRequest);
    };
  }, [available, refresh]);

  function beginAction(action: LifecycleAction) {
    if (!available || !accountCurrent.current || actionInFlight.current) return null;
    const token = Symbol(action);
    actionInFlight.current = token;
    lifecycleGuard.invalidateStatusRequests();
    statusInFlight.current = null;
    setLoading(false);
    setBusy(action);
    setError(null);
    setMessage(null);
    return { generation: lifecycleGuard.captureIdentity(), token };
  }

  function finishAction({ generation, token }: { generation: number; token: symbol }) {
    if (actionInFlight.current !== token || !lifecycleGuard.isCurrentIdentity(generation)) return;
    actionInFlight.current = null;
    setBusy(null);
    if (foregroundRefreshPending.current) void refresh("foreground");
  }

  async function announceDeletion(data: LifecycleStatus, text: string, generation: number) {
    if (data.request) {
      clearAccountLifecycleRequestId(lifecycleSessionStorage(), expectedUserId, "request-deletion", data.request.request_id);
    }
    // The operation's receipt identifies its own request. Another tab may
    // already have started or cancelled a different request on this account.
    const current = await refresh("receipt");
    if (!lifecycleGuard.isCurrentIdentity(generation)) return;
    if (!current) applyStatus(data);
    if (!current || sameRequest(current.request, data.request)) {
      setMessage({ text, request: data.request ?? undefined });
    }
  }

  async function exportData() {
    if (saveInFlight.current) return;
    const action = beginAction("export");
    if (!action) return;
    const { generation } = action;
    clearExportDownload();
    let requestId: string | null = null;
    try {
      const currentRequestId = getOrCreateAccountLifecycleRequestId(
        lifecycleSessionStorage(), expectedUserId, "export",
      );
      requestId = currentRequestId;
      const data = await invoke("export", currentRequestId);
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      const account = data && typeof data === "object" && "account" in data ? data.account : null;
      if (!account || typeof account !== "object" || !("id" in account)
          || typeof account.id !== "string" || account.id.toLowerCase() !== expectedUserId.toLowerCase()) {
        throw new Error("Cosign couldn’t confirm the account for this export. Try again.");
      }
      const blob = new Blob([JSON.stringify(data, null, 2)], { type: "application/json" });
      setPreparedExport({ blob, name: fileName() });
      clearAccountLifecycleRequestId(lifecycleSessionStorage(), expectedUserId, "export", currentRequestId);
      setExportRetryAvailable(false);
      setMessage({ text: "Your data export is ready. Save it to this device." });
    } catch (cause) {
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      if (cause instanceof OwnerSessionMismatchError) {
        invalidateAccount();
        return;
      }
      setExportRetryAvailable(requestId !== null);
      setError(cause instanceof Error ? cause.message : "Cosign couldn’t prepare your export. Try again.");
    } finally {
      finishAction(action);
    }
  }

  async function savePreparedExport() {
    if (!preparedExport || !accountCurrent.current || saveInFlight.current || actionInFlight.current) return;
    const generation = lifecycleGuard.captureIdentity();
    saveInFlight.current = true;
    setSavingExport(true);
    setError(null);
    try {
      await verifyAccountLifecycleOwner(client, expectedUserId);
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      const url = URL.createObjectURL(preparedExport.blob);
      exportUrls.current.add(url);
      const link = document.createElement("a");
      link.href = url;
      link.download = preparedExport.name;
      try {
        document.body.append(link);
        link.click();
      } finally {
        link.remove();
        window.setTimeout(() => {
          if (exportUrls.current.delete(url)) URL.revokeObjectURL(url);
        }, 1000);
      }
    } catch (cause) {
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      if (cause instanceof OwnerSessionMismatchError) invalidateAccount();
      else setError(cause instanceof Error ? cause.message : "Cosign couldn’t save your data export. Try again.");
    } finally {
      if (lifecycleGuard.isCurrentIdentity(generation)) {
        saveInFlight.current = false;
        setSavingExport(false);
      }
    }
  }

  async function requestDeletion() {
    const action = beginAction("request-deletion");
    if (!action) return;
    const { generation } = action;
    let requestId: string | null = null;
    try {
      const currentRequestId = getOrCreateAccountLifecycleRequestId(
        lifecycleSessionStorage(), expectedUserId, "request-deletion",
      );
      requestId = currentRequestId;
      const data = await invoke("request-deletion", currentRequestId);
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      if (!isLifecycleStatus(data) || !data.request || data.request.request_id !== currentRequestId || data.request.status !== "requested") {
        throw new Error("Cosign couldn’t confirm the deletion request status.");
      }
      await announceDeletion(data, "Your deletion request is ready for confirmation. Your account has not been deleted.", generation);
    } catch (cause) {
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      const message = cause instanceof Error ? cause.message : "Cosign couldn’t start the deletion request. Try again.";
      const recovered = requestId ? await refresh() : null;
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      if (requestId && recovered?.request && recovered.request.status !== "cancelled") {
        clearAccountLifecycleRequestId(lifecycleSessionStorage(), expectedUserId, "request-deletion", requestId);
        setMessage({ request: recovered.request, text: recovered.request.request_id === requestId
          ? "Your deletion request was received. Your account has not been deleted."
          : "An open deletion request already exists for this account." });
        setError(null);
        return;
      }
      if (requestId && recovered?.request?.request_id === requestId && recovered.request.status === "cancelled") {
        clearAccountLifecycleRequestId(lifecycleSessionStorage(), expectedUserId, "request-deletion", requestId);
        setMessage({ request: recovered.request, text: "That request was already cancelled. Start a new request to reopen the process." });
        setError(null);
        return;
      }
      setError(message);
    } finally {
      finishAction(action);
    }
  }

  async function confirmDeletion() {
    if (status?.request?.status !== "requested" || status.preflight?.eligible === false
        || confirmation !== CONFIRMATION_PHRASE) return;
    const action = beginAction("confirm-deletion");
    if (!action) return;
    const { generation } = action;
    const requestId = status.request.request_id;
    try {
      const data = await invoke("confirm-deletion", requestId, confirmation);
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      if (!isDeletionRequestStatus(data, requestId, "confirmed_pending_review")) {
        throw new Error("Cosign couldn’t confirm the request status.");
      }
      await announceDeletion(data, REVIEW_CONFIRMED, generation);
    } catch (cause) {
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      const message = cause instanceof Error ? cause.message : "Cosign couldn’t confirm the request. Try again.";
      const recovered = await refresh();
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      if (recovered?.request?.request_id === requestId && recovered.request.status === "confirmed_pending_review") {
        setConfirmation("");
        setMessage({ request: recovered.request, text: REVIEW_CONFIRMED });
        setError(null);
        return;
      }
      setError(message);
    } finally {
      finishAction(action);
    }
  }

  async function cancelDeletion() {
    if (!status?.request) return;
    const action = beginAction("cancel-deletion");
    if (!action) return;
    const { generation } = action;
    const requestId = status.request.request_id;
    try {
      const data = await invoke("cancel-deletion", requestId);
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      if (!isDeletionRequestStatus(data, requestId, "cancelled")) {
        throw new Error("Cosign couldn’t confirm the cancellation status.");
      }
      await announceDeletion(data, "The deletion request was cancelled. Your account remains active.", generation);
    } catch (cause) {
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      const message = cause instanceof Error ? cause.message : "Cosign couldn’t cancel the request. Try again.";
      const recovered = await refresh();
      if (!lifecycleGuard.isCurrentIdentity(generation)) return;
      if (recovered?.request?.request_id === requestId && recovered.request.status === "cancelled") {
        clearAccountLifecycleRequestId(lifecycleSessionStorage(), expectedUserId, "request-deletion", requestId);
        setConfirmation("");
        setMessage({ request: recovered.request, text: "The deletion request was cancelled. Your account remains active." });
        setError(null);
        return;
      }
      setError(message);
    } finally {
      finishAction(action);
    }
  }

  const request = status?.request ?? null;
  const confirmationBlocked = request?.status === "requested" && status?.preflight?.eligible === false;
  const canConfirm = request?.status === "requested" && !confirmationBlocked;
  const cancellationDeadline = request?.cancellation_deadline_at
    ? Date.parse(request.cancellation_deadline_at) : Number.NaN;
  const canCancel = request?.status === "requested"
    || request?.status === "confirmed_pending_review"
    || (request?.status === "scheduled"
      && (!Number.isFinite(cancellationDeadline) || cancellationDeadline > Date.now()));
  const preflightReasons = deletionPreflightReasons(status?.preflight);
  const visibleError = error ?? statusError;
  const accountChanged = visibleError === ACCOUNT_CHANGED;
  const needsSignIn = visibleError?.includes("Sign in again") || visibleError?.includes("sign-in has expired");

  return <div className={styles.controls}>
    {!available ? <p className={styles.state} role="status">
      Account export and deletion requests aren’t enabled in this build. Your account and data are unchanged.
    </p> : null}
    {available && loading ? <p className={styles.state} role="status">Loading your request status…</p> : null}
    {!loading && visibleError && !status ? <div className={styles.state} role="alert">
      <p>{visibleError}</p>
      {accountChanged
        ? <button type="button" onClick={() => window.location.reload()}>Reload account settings</button>
        : needsSignIn
        ? <Link href="/auth?mode=signin&next=%2Fsettings%2Faccount&reauth=1">Sign in again</Link>
        : <button type="button" onClick={() => void refresh()}>Try again</button>}
    </div> : null}

    {request ? <section className={`${styles.request}${request.status === "cancelled" ? ` ${styles.cancelled}` : ""}`}
      aria-labelledby="deletion-request-status-title">
      <div className={styles.requestSummary}>
        <span className={styles.requestIcon}><RequestStatusIcon cancelled={request.status === "cancelled"}/></span>
        <div className={styles.requestCopy}>
          <h3 id="deletion-request-status-title">{safeRequestStatus(request.status)}</h3>
          <p>Request opened {new Date(request.requested_at).toLocaleString()}.</p>
          {request.status === "confirmed_pending_review"
            ? <p>Your account remains active while Cosign reviews the request. You can cancel it while it is under review. The Owner has not approved a cancellation period, so this request cannot be scheduled.</p> : null}
          {request.status === "confirmed_pending_review" && request.cancellation_deadline_at ? <p>
            You can cancel the request until {formattedDate(request.cancellation_deadline_at)}.
          </p> : null}
          {request.status === "scheduled" ? <p>
            A cancellation deadline is on file ({formattedDate(request.cancellation_deadline_at) ?? "date unavailable"}), but the Owner has not approved the cancellation period. This request cannot proceed; your account remains active.
          </p> : null}
          {request.status === "processing" ? <p>Your account remains active while the deletion request is reviewed. Contact support if you need help.</p> : null}
          {request.status === "completed" ? <p>The deletion process has finished.</p> : null}
        </div>
      </div>
      {canConfirm ? <div className={styles.confirmation}>
        <label htmlFor="account-deletion-confirmation">Type <strong>{CONFIRMATION_PHRASE}</strong> to confirm.</label>
        <input id="account-deletion-confirmation" value={confirmation} onChange={(event) => setConfirmation(event.target.value)} autoComplete="off" spellCheck={false}/>
        <button type="button" onClick={() => void confirmDeletion()} disabled={busy !== null || confirmation !== CONFIRMATION_PHRASE}>
          {busy === "confirm-deletion" ? "Confirming…" : "Confirm deletion request"}
        </button>
        <p>You may need to sign in again before Cosign accepts confirmation.</p>
      </div> : null}
      {canCancel ? <button className={styles.cancel} type="button" onClick={() => void cancelDeletion()} disabled={busy !== null}>
        {busy === "cancel-deletion" ? "Cancelling…" : "Cancel request"}
      </button> : null}
    </section> : null}

    {preflightReasons.length || confirmationBlocked ? <div className={styles.review} aria-label="Deletion checks">
      <div role="status">
        <strong className={styles.reviewTitle}>
          {confirmationBlocked ? "Before you can confirm" : "Before deletion can proceed"}
        </strong>
        {preflightReasons.length > 0 && <ul>{preflightReasons.map((reason) => <li key={reason}>{reason}</li>)}</ul>}
      </div>
      {!!status?.preflight?.workspace_ownership_transfer_count && ownershipTeams.length > 0 &&
        <ul>{ownershipTeams.map((team) => <li key={team.id}>
          <Link href={`/app/brand/team?workspace=${encodeURIComponent(team.id)}`}>Manage {team.name} team</Link>
        </li>)}</ul>}
      {confirmationBlocked && <button className={styles.cancel} type="button"
        onClick={() => void refresh()} disabled={loading || busy !== null}>
        Refresh deletion checks
      </button>}
    </div> : null}

    {available ? <div className={styles.actions}>
      <section className={styles.action} aria-labelledby="account-export-title">
        <div className={styles.actionIntro}>
          <span className={styles.actionIcon}><DownloadIcon/></span>
          <div>
            <h3 id="account-export-title">Download your data</h3>
            <p>Request a copy of the account information Cosign can export.</p>
          </div>
        </div>
        <div className={styles.actionFooter}>
          <button type="button" onClick={() => void exportData()} disabled={accountChanged || loading || busy !== null || savingExport}>
            {busy === "export" ? "Preparing export…" : exportRetryAvailable ? "Retry export" : "Download account data"}
          </button>
        </div>
        {preparedExport ? <button className={styles.exportDownload} type="button"
          disabled={savingExport || busy !== null} onClick={() => void savePreparedExport()}>
          {savingExport ? "Checking your sign-in…" : "Save data export"}
        </button> : null}
      </section>

      <section className={`${styles.action} ${styles.danger}`} aria-labelledby="account-deletion-title">
        <div className={styles.actionIntro}>
          <span className={styles.actionIcon}><DeleteIcon/></span>
          <div>
            <h3 id="account-deletion-title">Delete your account</h3>
            <p>Submit a request for review. Your account stays active, and you can cancel while the request is under review.</p>
          </div>
        </div>
        <div className={styles.actionFooter}>
          {!request || request.status === "cancelled" ? <button type="button" onClick={() => void requestDeletion()} disabled={loading || status === null || busy !== null}>
            {busy === "request-deletion" ? "Starting request…" : "Start deletion request"}
          </button> : null}
        </div>
      </section>
    </div> : null}

    {status?.outstanding_checks?.length ? <details className={styles.review}>
      <summary>Review steps still required before deletion</summary>
      <ul>{status.outstanding_checks.map((check) => <li key={check.gate}>{check.label}</li>)}</ul>
    </details> : null}

    {visibleError && status ? <p className={styles.error} role="alert">{visibleError}
      {needsSignIn
        ? <> <Link href="/auth?mode=signin&next=%2Fsettings%2Faccount&reauth=1">Sign in again</Link></> : null}
    </p> : null}
    {message ? <p className={styles.message} role="status">{message.text}</p> : null}
    {status?.deletion_execution_enabled === false || status?.review_required ? <p className={styles.note}>Account removal is not automated. Your account stays available until review and the deletion process are ready.</p> : null}
  </div>;
}
