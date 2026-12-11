"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { formatMinorCurrency } from "@/lib/money-format.mjs";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { contractInstallments, validContractInstallments, type InstallmentDeliverable } from "@/lib/contract-payment-plan";
import { listDealDeliverables } from "@/lib/supabase/deal-deliverables";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import { ContractInstallments } from "./contract-installments";
import {
  contractActionKey,
  contractConsentKey,
  DealContractLifecycleError,
  getDealContractLifecycleStatus,
  markCreatorDealContractReviewed,
  signCurrentDealContract,
  startSignedDeal,
  type DealContractAction,
  type DealContractLifecycleStatus,
} from "@/lib/supabase/deal-contract-lifecycle";
import type { CreatorDealStage } from "@/lib/supabase/creator-deals";
import styles from "./creator-deal-contract-panel.module.css";

function term(terms: Record<string, unknown> | null, key: string): string | null {
  const value = terms?.[key];
  return typeof value === "string" && value.trim() ? value.trim() : null;
}

function compensation(status: DealContractLifecycleStatus): string {
  const amount = status.commercial_terms?.flat_pay_minor;
  const currency = status.commercial_terms?.currency_code;
  return typeof amount === "number" && Number.isSafeInteger(amount)
      && amount >= 0 && typeof currency === "string"
    ? formatMinorCurrency(amount, currency) ?? "Amount unavailable"
    : "See agreement terms";
}

function paymentSchedule(status: DealContractLifecycleStatus): string | null {
  return term(status.commercial_terms?.draft_terms as Record<string, unknown> | null,
    "payment_schedule");
}

function installmentSchedule(status: DealContractLifecycleStatus | null) {
  const schedule = status ? paymentSchedule(status) : null;
  return schedule === "weekly" || schedule === "biweekly" || schedule === "monthly" ? schedule : null;
}

function campaignAccountRequirementRows(status: DealContractLifecycleStatus): [string, string][] {
  const category = status.commercial_terms?.category_details;
  if (!category || typeof category !== "object" || Array.isArray(category)) return [];

  const details = category as Record<string, unknown>;
  const rows: [string, string][] = [];
  if (details.creator_account_setup === "new_account") {
    rows.push(["Creator account", "Creator makes a new account for this campaign"]);
  } else if (details.creator_account_setup === "existing_account") {
    rows.push(["Creator account", "Creator uses an existing account"]);
  }
  if (typeof details.follower_minimum === "number"
      && Number.isSafeInteger(details.follower_minimum) && details.follower_minimum >= 0) {
    rows.push(["Minimum followers", new Intl.NumberFormat("en-US").format(details.follower_minimum)]);
  }
  const accountAge = {
    none: "No minimum",
    "3_months": "At least 3 months",
    "6_months": "At least 6 months",
    "1_year": "At least 1 year",
  }[details.account_age_minimum as "none" | "3_months" | "6_months" | "1_year"];
  if (accountAge) rows.push(["Minimum account age", accountAge]);
  return rows;
}

function AgreementTerms({ status, work, waiting }: {
  status: DealContractLifecycleStatus;
  work: InstallmentDeliverable[] | null;
  waiting: boolean;
}) {
  const draftTerms = status.commercial_terms?.draft_terms as Record<string, unknown> | null;
  const additionalTerms = term(draftTerms, "additional_terms");
  const rows: [string, string][] = [
    ["Compensation", compensation(status)],
    ["Commission", term(status.commercial_terms, "commission_terms") ?? "None listed"],
    ["Deliverables", term(status.commercial_terms, "deliverables_summary") ?? "See campaign brief"],
    ["Payment schedule", paymentSchedule(status) ?? "See agreement"],
    ...campaignAccountRequirementRows(status),
  ];
  if (additionalTerms) rows.push(["Additional terms", additionalTerms]);
  const installments = agreementInstallments(status, work);
  return <><dl className={styles.terms}>
    {rows.map(([label, value]) => <div key={label}><dt>{label}</dt><dd>{value}</dd></div>)}
  </dl>
    {installments ? <ContractInstallments {...installments} />
      : installmentSchedule(status) && <p className={styles.notice} role="status">
        {waiting ? "Loading installment terms…" : "Installment details could not load. Refresh the agreement to continue."}
      </p>}
  </>;
}

function agreementInstallments(status: DealContractLifecycleStatus | null, work: InstallmentDeliverable[] | null) {
  const schedule = installmentSchedule(status);
  if (!schedule || !work || !status) return null;
  const installments = contractInstallments(status.commercial_terms);
  const currency = status.commercial_terms?.currency_code;
  const total = status.commercial_terms?.flat_pay_minor;
  return installments && typeof currency === "string" && /^[A-Z]{3}$/.test(currency) && typeof total === "number"
    && validContractInstallments(installments, schedule, total, work)
    ? { installments, deliverables: work, currency } : null;
}

const legalApprovalBlocker = {
  review: "Review is paused until this workspace’s legal template and signing policy are approved.",
  sign: "Signing is paused until this workspace’s legal template and signing policy are approved.",
  start: "Starting work is paused until this workspace’s legal template and signing policy are approved.",
} as const;

function blockerCopy(
  status: DealContractLifecycleStatus,
  action: "review" | "sign" | "start",
): string {
  if (status.blocker_code === "legal_approval_required") {
    return legalApprovalBlocker[action];
  }
  if (status.blocker_code === "draft_terms_incomplete") {
    return "The agreement is missing terms required for review.";
  }
  if (status.blocker_code === "agreement_not_sent") {
    return "The Brand has not sent this agreement for review yet.";
  }
  if (status.blocker_code === "lifecycle_transition_unavailable") {
    return "This agreement cannot move to the next step from its current status.";
  }
  return `This agreement cannot proceed to ${action === "review" ? "review" : action === "sign" ? "signing" : "work start"} from its current status.`;
}

export type CreatorAgreementProgress =
  | "preparing" | "review" | "sign" | "start" | "approval" | "withdrawn"
  | "view" | "pending" | "unavailable";

function agreementProgress(
  status: DealContractLifecycleStatus, work: InstallmentDeliverable[] | null,
): CreatorAgreementProgress {
  if (status.can_start) return "start";
  if (status.contract_state === "draft_generated" || status.contract_state === "brand_review") return "preparing";
  if (status.contract_state === "withdrawn_pre_start") return "withdrawn";
  if (status.contract_state === "sent" || status.contract_state === "creator_review") {
    const termsReady = !installmentSchedule(status) || agreementInstallments(status, work) !== null;
    if (termsReady && status.can_review && status.signing_policy_version) return "review";
    if (termsReady && status.can_sign && contractConsentKey(status)) return "sign";
    return status.blocker_code === "legal_approval_required" ? "approval" : "view";
  }
  if (status.contract_state === "signed" || status.contract_state === "completed_archive") return "view";
  return "pending";
}

export function CreatorDealContractPanel({
  dealId, userId, stage, refreshVersion, onStageChange, onProgressChange,
}: {
  dealId: string;
  userId: string;
  stage: CreatorDealStage;
  refreshVersion: number;
  onStageChange: (stage: CreatorDealStage) => void;
  onProgressChange: (progress: CreatorAgreementProgress) => void;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [loadedStatus, setStatus] = useState<DealContractLifecycleStatus | null>(null);
  const [work, setWork] = useState<InstallmentDeliverable[] | null>(null);
  const status = loadedStatus?.deal_id === dealId ? loadedStatus : null;
  const installmentTermsReady = !installmentSchedule(status) || agreementInstallments(status, work) !== null;
  const [loading, setLoading] = useState(true);
  const [failure, setFailure] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [signature, setSignature] = useState("");
  const [acceptedConsentKey, setAcceptedConsentKey] = useState<string | null>(null);
  const [pendingAction, setPendingAction] = useState<{
    key: string; requestId: string; action: "review" | "sign" | "start";
  } | null>(null);
  const consentKey = contractConsentKey(status);
  const consentAccepted = consentKey !== null && consentKey === acceptedConsentKey;
  const versionKey = status && JSON.stringify([
    status.deal_id, status.contract_version, status.signing_policy_version,
  ]);
  const pendingReview = pendingAction?.action === "review" && pendingAction.key === versionKey;
  const pendingSignature = pendingAction?.action === "sign" && pendingAction.key === consentKey;
  const pendingStart = pendingAction?.action === "start" && pendingAction.key === versionKey;
  const statusRequest = useRef(0);
  const actionInFlight = useRef<"review" | "sign" | "start" | null>(null);

  const refresh = useCallback(async (confirmedMessage?: string) => {
    const request = ++statusRequest.current;
    setLoading(true);
    setFailure(null);
    if (confirmedMessage) setStatus(null);
    try {
      const result = await getDealContractLifecycleStatus(client, userId, dealId);
      const items = installmentSchedule(result)
        ? await runWithOwnerAccess(client, userId, (ownerClient) => listDealDeliverables(ownerClient, dealId)).catch(() => null)
        : null;
      if (request !== statusRequest.current) return null;
      setStatus(result);
      setWork(items);
      onStageChange(result.deal_stage);
      onProgressChange(agreementProgress(result, items));
      return result;
    } catch (cause) {
      if (request === statusRequest.current) {
        if (cause instanceof DealContractLifecycleError && cause.code === "unavailable") {
          setStatus(null);
          setWork(null);
          setPendingAction(null);
          setSignature("");
          setAcceptedConsentKey(null);
        }
        setFailure(confirmedMessage ?? "Contract status is unavailable.");
        onProgressChange("unavailable");
      }
      return null;
    } finally {
      if (request === statusRequest.current) setLoading(false);
    }
  }, [client, dealId, userId, onStageChange, onProgressChange]);

  useEffect(() => {
    void refresh();
    return () => { statusRequest.current += 1; };
  }, [refresh, refreshVersion]);

  async function recoverActionFailure(cause: unknown, action: Exclude<DealContractAction, "send">, attemptedKey: string) {
    if (cause instanceof DealContractLifecycleError && cause.code !== "retryable") {
      setPendingAction(null);
      setAcceptedConsentKey(null);
      if (cause.code !== "invalid_request") await refresh();
    } else {
      const current = await refresh();
      if (current && contractActionKey(current, action) !== attemptedKey) {
        setPendingAction(null);
        setAcceptedConsentKey(null);
        setSignature("");
        setFailure("We couldn’t confirm your request. Check the current agreement status.");
        return;
      }
    }
    setFailure(cause instanceof Error ? cause.message : "Agreement actions are unavailable.");
  }

  async function markReviewed() {
    if (!status?.can_review || !status.signing_policy_version || !versionKey
        || !installmentTermsReady || loading || busy || actionInFlight.current) return;
    actionInFlight.current = "review";
    const requestId = pendingReview ? pendingAction.requestId : crypto.randomUUID();
    setPendingAction({ key: versionKey, requestId, action: "review" });
    setBusy(true);
    setFailure(null);
    try {
      await markCreatorDealContractReviewed(client, {
        expectedUserId: userId, dealId, expectedVersion: status.contract_version,
        policyVersion: status.signing_policy_version, requestId,
      });
      setPendingAction(null);
      await refresh("Review recorded. Refresh to load the current agreement status.");
    } catch (cause) {
      await recoverActionFailure(cause, "review", versionKey);
    } finally {
      actionInFlight.current = null;
      setBusy(false);
    }
  }

  async function sign() {
    if (!status?.can_sign || !status.signing_policy_version || !status.terms_sha256
        || !status.legal_template_sha256 || !status.signature_kind
        || !consentKey || !consentAccepted || !signature.trim()
        || !installmentTermsReady || loading || busy || actionInFlight.current) return;
    actionInFlight.current = "sign";
    const requestId = pendingSignature ? pendingAction.requestId : crypto.randomUUID();
    setPendingAction({ key: consentKey, requestId, action: "sign" });
    setBusy(true);
    setFailure(null);
    try {
      await signCurrentDealContract(client, {
        expectedUserId: userId, dealId, expectedVersion: status.contract_version,
        policyVersion: status.signing_policy_version, termsSha256: status.terms_sha256,
        templateSha256: status.legal_template_sha256, signatureKind: status.signature_kind,
        signatureValue: signature.trim(), consentAccepted, requestId,
      });
      setPendingAction(null);
      setSignature("");
      setAcceptedConsentKey(null);
      await refresh("Signature recorded. Refresh to load the current agreement status.");
    } catch (cause) {
      await recoverActionFailure(cause, "sign", consentKey);
    } finally {
      actionInFlight.current = null;
      setBusy(false);
    }
  }

  async function start() {
    if (!status?.can_start || !status.signing_policy_version || !versionKey
        || loading || busy || actionInFlight.current) return;
    actionInFlight.current = "start";
    const requestId = pendingStart ? pendingAction.requestId : crypto.randomUUID();
    setPendingAction({ key: versionKey, requestId, action: "start" });
    setBusy(true);
    setFailure(null);
    try {
      await startSignedDeal(client, {
        expectedUserId: userId, dealId, expectedVersion: status.contract_version,
        policyVersion: status.signing_policy_version, requestId,
      });
      setPendingAction(null);
      await refresh("Work start recorded. Refresh to load the current deal status.");
    } catch (cause) {
      await recoverActionFailure(cause, "start", versionKey);
    } finally {
      actionInFlight.current = null;
      setBusy(false);
    }
  }

  const visible = status && (status.contract_state === "sent"
    || status.contract_state === "creator_review" || status.contract_state === "signed"
    || status.contract_state === "completed_archive" || status.contract_state === "withdrawn_pre_start"
    || status.can_start
    || (stage === "signed_pre_start" && !status.lifecycle_enabled));
  if (!visible && !failure && !(loading && (busy || stage === "signed_pre_start"))) {
    return <section className={styles.panel} aria-labelledby="deal-contract-heading">
      <div className={styles.heading}>
        <div><p className={styles.eyebrow}>Agreement</p><h2 id="deal-contract-heading">Contract</h2></div>
        <button type="button" className={styles.refresh} onClick={() => void refresh()}
          disabled={loading} aria-label="Refresh contract status">Refresh</button>
      </div>
      <p className={styles.notice} role="status">{loading ? "Loading agreement status…"
        : status?.contract_state === "draft_generated" || status?.contract_state === "brand_review"
          ? "The Brand is preparing the agreement. You can review it when it is sent."
          : "Agreement details are not available yet."}</p>
    </section>;
  }

  return <section className={styles.panel} aria-labelledby="deal-contract-heading">
    <div className={styles.heading}>
      <div>
        <p className={styles.eyebrow}>Agreement</p>
        <h2 id="deal-contract-heading">Contract</h2>
      </div>
      <div className={styles.headingMeta}>
        {status && <span>Version {status.contract_version}</span>}
        <button type="button" className={styles.refresh} onClick={() => void refresh()}
          disabled={loading || busy} aria-label="Refresh contract status">Refresh</button>
      </div>
    </div>
    {failure && <p className={styles.error} role="alert">{failure}</p>}
    {loading && !status && <p className={styles.notice} role="status">Loading agreement status…</p>}
    {status?.contract_state === "sent" && <>
      <AgreementTerms status={status} work={work} waiting={loading} />
      {status.legal_template && <details className={styles.document}>
        <summary>Read agreement</summary>
        <pre>{status.legal_template}</pre>
      </details>}
      {status.can_review && <button type="button" className={styles.action}
        disabled={loading || busy || !installmentTermsReady} onClick={() => void markReviewed()}>
        {busy ? "Opening…" : pendingReview ? "Retry review" : "Review agreement"}
      </button>}
      {!status.can_review && <p className={styles.notice}>
        {status.lifecycle_enabled ? "This agreement is not available for review from this account or state." : blockerCopy(status, "review")}
      </p>}
    </>}
    {status?.contract_state === "creator_review" && <>
      <AgreementTerms status={status} work={work} waiting={loading} />
      {status.legal_template && <details className={styles.document} open>
        <summary>Agreement text</summary>
        <pre>{status.legal_template}</pre>
      </details>}
      {status.can_sign && consentKey && status.signature_kind && <div className={styles.sign}>
        <label htmlFor="deal-contract-signature">
          {status.signature_kind === "initials" ? "Your initials" : "Type your name"}
        </label>
        <input id="deal-contract-signature" value={signature} maxLength={120}
          autoComplete={status.signature_kind === "typed_name" ? "name" : "off"}
          disabled={loading || busy || pendingSignature || !installmentTermsReady}
          onChange={(event) => setSignature(event.target.value)} />
        <label className={styles.consent}>
          <input type="checkbox" checked={consentAccepted} disabled={loading || busy || pendingSignature || !installmentTermsReady}
            onChange={(event) => setAcceptedConsentKey(event.target.checked ? consentKey : null)} />
          <span>{status.consent_statement}</span>
        </label>
        <button type="button" className={styles.action}
          disabled={loading || busy || !signature.trim() || !consentAccepted || !installmentTermsReady}
          onClick={() => void sign()}>
          {busy ? "Signing…" : pendingSignature ? "Retry signature" : "Sign agreement"}
        </button>
      </div>}
      {(!status.can_sign || !consentKey) &&
        <p className={styles.notice}>{status.lifecycle_enabled
          ? "Signing details are unavailable for this agreement. Refresh to check again."
          : blockerCopy(status, "sign")}</p>}
    </>}
    {status?.contract_state === "withdrawn_pre_start" &&
      <p className={styles.notice}>Withdrawn by the Brand before work started.</p>}
    {(status?.contract_state === "signed" || status?.contract_state === "completed_archive"
      || (status?.contract_state === "withdrawn_pre_start" && status.terms_sha256)) && <>
      {status.contract_state !== "withdrawn_pre_start" && <p className={styles.notice}>Agreement signed</p>}
      <AgreementTerms status={status} work={work} waiting={loading} />
      {status.legal_template && <details className={styles.document}>
        <summary>Read signed agreement</summary>
        <pre>{status.legal_template}</pre>
      </details>}
      <a className={styles.copyLink} href={`/agreements/${encodeURIComponent(dealId)}/${status.contract_version}`}
        target="_blank" rel="noopener noreferrer">
        Open signed copy <span aria-hidden="true">↗</span>
      </a>
      {status.can_start && <button type="button" className={styles.action}
        disabled={loading || busy} onClick={() => void start()}>
        {busy ? "Starting…" : pendingStart ? "Retry start" : "Start work"}
      </button>}
      {status.deal_stage === "signed_pre_start" && !status.can_start &&
        <p className={styles.notice}>{status.lifecycle_enabled
          ? "This deal cannot be started from this account or state."
          : blockerCopy(status, "start")}</p>}
    </>}
  </section>;
}
