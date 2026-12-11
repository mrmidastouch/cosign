"use client";

import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { CampaignDraftSaveSession } from "@/lib/campaign-draft-save";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { BrandBillingTrigger } from "@/components/brand/brand-billing";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { subscribeToMyNotificationChanges } from "@/lib/supabase/in-app-notifications";
import { isBrandInboxAccessError as isWorkspaceAccessError } from "@/lib/brand-inbox-refresh";
import { oldestDealCursor, refreshDealPages } from "@/lib/deal-page-refresh";
import { startVisibleOnlineRefreshPoll } from "@/lib/visible-online-refresh-poll";
import { formatMinorCurrency } from "@/lib/money-format.mjs";
import { BrandContractTemplatePanel } from "@/components/brand/brand-contract-template-panel";
import { BrandContractInstallmentEditor } from "@/components/brand/brand-contract-installment-editor";
import { ContractInstallments } from "@/components/deals/contract-installments";
import { buildContractInstallments, contractInstallments, installmentDraftFromSaved, validContractInstallments,
  type InstallmentDeliverable, type InstallmentEditorDraft } from "@/lib/contract-payment-plan";
import { listDealDeliverables } from "@/lib/supabase/deal-deliverables";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import styles from "./brand-contracts.module.css";
import {
  getBrandContractCard,
  listBrandContractCards,
  saveBrandContractDraftTerms,
  type BrandContractCard,
  type BrandContractCursor,
  type BrandContractDraftInput,
  type BrandContractTemplate,
  type ContractPaymentSchedule,
} from "@/lib/supabase/brand-contracts";
import {
  contractActionKey,
  contractConsentKey,
  getDealContractLifecycleStatus,
  sendDealContractForCreatorReview,
  type DealContractLifecycleStatus,
} from "@/lib/supabase/deal-contract-lifecycle";

const kindLabels = {
  tiktok_shop: "TikTok Shop",
  ugc: "UGC",
  meta_ads: "Meta Ads",
} as const;
const scheduleOptions: { value: ContractPaymentSchedule; label: string }[] = [
  { value: "weekly", label: "Weekly" },
  { value: "biweekly", label: "Bi-weekly" },
  { value: "monthly", label: "Monthly" },
  { value: "on_completion", label: "On completion" },
];

type LoadState = "loading" | "ready" | "error" | "more" | "more_error" | "access_denied";
type SaveSession = CampaignDraftSaveSession<BrandContractDraftInput>;

function amount(minor: number | null, currency: string | null): string {
  if (minor === null || !currency || !Number.isSafeInteger(minor) || minor < 0) {
    return "Not set on the campaign";
  }
  return formatMinorCurrency(minor, currency) ?? "Amount unavailable";
}

function deadline(value: string | null): string {
  if (!value) return "Not set on the campaign";
  const date = new Date(value);
  return Number.isFinite(date.getTime())
    ? new Intl.DateTimeFormat(undefined, {
      year: "numeric", month: "short", day: "numeric",
    }).format(date)
    : "Not set on the campaign";
}

function campaignAccountRequirementRows(terms: Record<string, unknown> | null | undefined): [string, string][] {
  const category = terms?.category_details;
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

function contractStatus(card: BrandContractCard): string {
  const labels: Record<string, string> = {
    draft_generated: "Private draft · unsent",
    brand_review: "Brand review",
    sent: "Sent to Creator",
    creator_review: "Creator reviewed · unsigned",
    negotiating: "In discussion",
    superseded: "Superseded",
    signed: "Signed",
    withdrawn_pre_start: "Withdrawn before start",
    voided: "Voided",
    completed_archive: "Archived",
  };
  return labels[card.contract_state] ?? "Status unavailable";
}

type DealStagePresentation = Readonly<{ label: string; detail: string | null }>;

const dealStagePresentation: Record<BrandContractCard["deal_stage"], DealStagePresentation> = {
  accepted_or_outreach: {
    label: "Agreement not started",
    detail: "Accepted campaign or offer is ready for terms.",
  },
  contract_pending: {
    label: "Contract pending",
    detail: null,
  },
  signed_pre_start: {
    label: "Signed · not started",
    detail: "Work has not started under the signed terms.",
  },
  in_progress: {
    label: "Work in progress",
    detail: "Work is underway under the signed terms.",
  },
  creator_marked_complete: {
    label: "Awaiting Brand approval",
    detail: "The Creator marked the work complete. Brand review is required.",
  },
  brand_dispute: {
    label: "Under review",
    detail: "This deal is marked as disputed.",
  },
  approved: {
    label: "Work approved",
    detail: "Payment details are not shown on this list.",
  },
  payment_due: {
    label: "Payment due",
    detail: "Payment is due under the signed terms. Cosign checkout isn’t available yet; contact Cosign before paying.",
  },
  payment_in_progress: {
    label: "Payment marked in progress",
    detail: "This older payment status isn’t verified by Cosign. New payments must use Cosign checkout.",
  },
  completed: {
    label: "Deal complete",
    detail: "This status does not confirm a payment transfer.",
  },
  read_only_archive: {
    label: "Archived",
    detail: "This deal is read-only.",
  },
};

function contractActionLabel(card: BrandContractCard): string {
  if (canEdit(card)) return "Edit private draft";
  if (card.contract_state === "draft_generated") return "Review draft";
  if (card.contract_state === "signed") return "View signed terms";
  return "View terms and status";
}

function rpcCode(cause: unknown): string | null {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" ? cause.code : null;
}

function saveError(cause: unknown): string {
  if (cause && typeof cause === "object" && "details" in cause && cause.details === "installment_plan_unavailable") {
    return "Installment drafts are unavailable in this environment.";
  }
  switch (rpcCode(cause)) {
    case "28000": return "Your session expired. Sign in again, then reopen this draft.";
    case "42501": return "This Brand workspace or contract is no longer available.";
    case "22023": return "Check the payment schedule and keep the extra terms under 5,000 characters.";
    case "23505": return "This save conflicts with an earlier request. Reload the draft before continuing.";
    case "40001": return "This draft changed in another session. The latest saved terms are being loaded.";
    case "55000": return "This contract is no longer an editable unsent draft.";
    default: return "The save could not be confirmed. Retry the same save to check its result.";
  }
}

function canEdit(card: BrandContractCard): boolean {
  return card.contract_state === "draft_generated"
    && (card.deal_stage === "contract_pending" || card.deal_stage === "accepted_or_outreach");
}

function contractReadOnlySummary(card: BrandContractCard): string {
  if (canEdit(card)) return "Private, unsent draft. Only your team can see it.";
  switch (card.contract_state) {
    case "draft_generated":
      return "Unsent draft. Editing isn’t available at this deal stage.";
    case "brand_review":
      return "Brand review. The displayed terms are read-only.";
    case "sent":
      return "Sent to the Creator for review. This version is read-only.";
    case "creator_review":
      return "The Creator reviewed this version. It is unsigned and read-only.";
    case "negotiating":
      return "In discussion. The displayed terms are read-only.";
    case "superseded":
      return "A newer version replaced this one. This version is read-only.";
    case "signed":
      return "Signed agreement. The displayed terms are read-only.";
    case "withdrawn_pre_start":
      return "Withdrawn before work started. This version is read-only.";
    case "voided":
      return "Voided agreement. This version is read-only.";
    case "completed_archive":
      return "Archived after completion. This version is read-only.";
  }
}

function agreementSendBlocker(status: DealContractLifecycleStatus | null): string {
  switch (status?.blocker_code) {
    case "legal_approval_required":
      return "Save this private draft now. Sending is available after the workspace has an approved legal template and signing policy.";
    case "draft_terms_incomplete":
      return "Choose a payment schedule and save the draft before sending it to the Creator.";
    case "agreement_not_sent":
      return "This agreement has not been sent to the Creator for review.";
    case "lifecycle_transition_unavailable":
      return "This agreement cannot move to Creator review from its current status.";
    default:
      return "Agreement sending is unavailable.";
  }
}

function lifecycleCode(cause: unknown): string | null {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" ? cause.code : null;
}

export function BrandContracts({ workspaceId, userId, brandName, campaignsReady = false,
  creatorsReady = false, inboxReady = false, billingReady = false,
  appearance = "system", deskReady = false, initialDealId }: {
  workspaceId: string;
  userId: string;
  brandName: string;
  initialDealId?: string;
  campaignsReady?: boolean;
  creatorsReady?: boolean;
  inboxReady?: boolean;
  billingReady?: boolean;
  appearance?: "light" | "dark" | "system";
  deskReady?: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [contracts, setContracts] = useState<BrandContractCard[]>([]);
  const [linkedLookup, setLinkedLookup] = useState<{ dealId: string; card: BrandContractCard | null } | null>(null);
  const [contractSearch, setContractSearch] = useState("");
  const contractSearchRef = useRef<HTMLInputElement>(null);
  const [cursor, setCursor] = useState<BrandContractCursor | null>(null);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [retry, setRetry] = useState(0);
  const loadedBoundary = useRef<BrandContractCursor | null>(null);
  const generation = useRef(0);
  const authGeneration = useRef(0);
  const sessionOwnerId = useRef<string | null | undefined>(undefined);
  const [authSessionOwnerId, setAuthSessionOwnerId] = useState<string | null | undefined>(undefined);
  const [authEpoch, setAuthEpoch] = useState(0);
  const initialDealHandled = useRef<string | null>(null);
  const [deepLinkFailure, setDeepLinkFailure] = useState(false);
  const [selectedDealId, setSelectedDealId] = useState<string | null>(null);
  const selected = contracts.find((row) => row.deal_id === selectedDealId)
    ?? (linkedLookup?.dealId === selectedDealId ? linkedLookup.card : null);
  const [baseVersion, setBaseVersion] = useState<number | null>(null);
  const [schedule, setSchedule] = useState<ContractPaymentSchedule | "">("");
  const [additionalTerms, setAdditionalTerms] = useState("");
  const [installmentEdits, setInstallmentEdits] = useState<InstallmentEditorDraft | null>(null);
  const [installmentWork, setInstallmentWork] = useState<{ dealId: string; items: InstallmentDeliverable[] | null } | null>(null);
  const [saveBusy, setSaveBusy] = useState(false);
  const [saveNotice, setSaveNotice] = useState<string | null>(null);
  const [saveFailure, setSaveFailure] = useState<string | null>(null);
  const [lifecycleStatus, setLifecycleStatus] = useState<DealContractLifecycleStatus | null>(null);
  const [lifecycleLoading, setLifecycleLoading] = useState(false);
  const [lifecycleFailure, setLifecycleFailure] = useState<string | null>(null);
  const [sendBusy, setSendBusy] = useState(false);
  const [brandSignature, setBrandSignature] = useState("");
  const [acceptedConsentKey, setAcceptedConsentKey] = useState<string | null>(null);
  const [sendAttempt, setSendAttempt] = useState<{
    dealId: string; version: number; policyVersion: string; termsSha256: string;
    signatureKind: "typed_name" | "initials"; signatureValue: string; requestId: string;
    consentKey: string;
  } | null>(null);
  const dialogRef = useRef<HTMLDialogElement>(null);
  const templateUseDialogRef = useRef<HTMLDialogElement>(null);
  const dialogAuthGeneration = useRef(0);
  const templateDialogAuthGeneration = useRef(0);
  const [templateToUse, setTemplateToUse] = useState<BrandContractTemplate | null>(null);
  const sessions = useRef(new Map<string, { version: number; session: SaveSession }>());

  function getSession(dealId: string, version: number): SaveSession {
    const existing = sessions.current.get(dealId);
    if (existing?.version === version) return existing.session;
    const session = new CampaignDraftSaveSession<BrandContractDraftInput>(
      version,
      (attempt) => saveBrandContractDraftTerms(
        client, userId, dealId, attempt.expectedVersion, attempt.requestId, attempt.input,
      ),
    );
    sessions.current.set(dealId, { version, session });
    return session;
  }

  const saveSession = useMemo(() => selected && baseVersion !== null
    ? getSession(selected.deal_id, baseVersion) : null,
  [selected?.deal_id, baseVersion, client]);
  const lifecycleMatchesSelected = Boolean(selected && lifecycleStatus
    && lifecycleStatus.deal_id === selected.deal_id
    && lifecycleStatus.contract_version === selected.contract_version);
  const installmentSchedule = schedule !== "" && schedule !== "on_completion" ? schedule : null;
  const currency = selected?.currency_code ?? null;
  const savedInstallments = lifecycleMatchesSelected ? contractInstallments(lifecycleStatus?.commercial_terms) : null;
  const workForInstallments = installmentWork?.dealId === selected?.deal_id ? installmentWork : null;
  const installmentPlanDraft = currency && savedInstallments && installmentSchedule
    ? installmentEdits ?? installmentDraftFromSaved(savedInstallments, currency) : null;
  const installments = installmentPlanDraft && installmentSchedule && currency
    ? buildContractInstallments(installmentPlanDraft, installmentSchedule, currency) : null;
  const fixedFee = selected?.flat_pay_minor ?? 0;
  const supportsInstallments = !!currency && fixedFee > 0 && !selected?.commission_terms?.trim();
  const validInstallmentPlan = Boolean(supportsInstallments && installments && installmentSchedule && workForInstallments?.items
    && validContractInstallments(installments, installmentSchedule, fixedFee, workForInstallments.items));
  const today = new Date().toISOString().slice(0, 10);
  const canSavePaymentPlan = !installmentSchedule || (validInstallmentPlan
    && !!installmentPlanDraft && installmentPlanDraft.firstDate >= today);
  const savedDraftMatchesForm = Boolean(selected
    && schedule === (selected.payment_schedule ?? "")
    && additionalTerms.trim() === (selected.additional_terms ?? "")
    && (!installmentSchedule || (validInstallmentPlan && JSON.stringify(installments) === JSON.stringify(savedInstallments))));
  const consentKey = lifecycleMatchesSelected ? contractConsentKey(lifecycleStatus) : null;
  const brandConsentAccepted = consentKey !== null && consentKey === acceptedConsentKey;
  const pendingSend = lifecycleStatus?.can_send && sendAttempt?.consentKey === consentKey
    ? sendAttempt : null;
  const authMatchesOwner = authSessionOwnerId === undefined
    ? null : authSessionOwnerId === userId.toLowerCase();

  function renderInstallmentPlan() {
    if (!selected || !installmentSchedule) return null;
    const items = workForInstallments?.items;
    if (!canEdit(selected)) {
      return validInstallmentPlan && installments && currency && items
        ? <ContractInstallments installments={installments} deliverables={items} currency={currency} />
        : <p className="brand-contracts__legal-note">Installment details are unavailable.</p>;
    }
    if (!supportsInstallments) return <p className="brand-contracts__legal-note">Installments require a fixed fee with no commission.</p>;
    if (items === null || lifecycleFailure || (lifecycleMatchesSelected && savedInstallments === null)) {
      return <p role="status">Installment details could not load. <button type="button"
        onClick={() => setRetry((value) => value + 1)}>Retry</button></p>;
    }
    if (items?.length === 0) return <p className="brand-contracts__legal-note">Installments require at least one pinned deliverable.</p>;
    if (!installmentPlanDraft || !items || !currency) return <p role="status">Loading installment details…</p>;
    return <BrandContractInstallmentEditor schedule={installmentSchedule} currency={currency}
      signedTotal={amount(fixedFee, currency)} draft={installmentPlanDraft} deliverables={items}
      minimumDate={today} valid={canSavePaymentPlan}
      disabled={saveBusy || sendBusy || !!pendingSend || !!saveSession?.hasPendingResult}
      onChange={(next) => { setInstallmentEdits(next); setSaveNotice(null); }} />;
  }

  const clearEditor = useCallback(() => {
    // Discard in-flight editor results before resetting the form.
    authGeneration.current += 1;
    setSelectedDealId(null);
    setBaseVersion(null);
    setSchedule("");
    setAdditionalTerms("");
    setInstallmentEdits(null);
    setInstallmentWork(null);
    setSaveBusy(false);
    setSaveNotice(null);
    setSaveFailure(null);
    setLifecycleStatus(null);
    setLifecycleLoading(false);
    setLifecycleFailure(null);
    setSendBusy(false);
    setBrandSignature("");
    setAcceptedConsentKey(null);
    setSendAttempt(null);
    if (dialogRef.current?.open) dialogRef.current.close();
  }, []);

  const clearWorkspaceData = useCallback(() => {
    generation.current += 1;
    loadedBoundary.current = null;
    setContracts([]);
    setLinkedLookup(null);
    setCursor(null);
    setTemplateToUse(null);
    setContractSearch("");
    setDeepLinkFailure(false);
    sessions.current.clear();
    clearEditor();
    if (templateUseDialogRef.current?.open) templateUseDialogRef.current.close();
  }, [clearEditor]);

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      const nextOwnerId = session?.user.id?.toLowerCase() ?? null;
      if (nextOwnerId === sessionOwnerId.current) return;
      sessionOwnerId.current = nextOwnerId;
      clearWorkspaceData();
      setAuthEpoch((value) => value + 1);
      setAuthSessionOwnerId(nextOwnerId);
      initialDealHandled.current = null;
      setLoadState(nextOwnerId === userId.toLowerCase() ? "loading" : "error");
    });
    return () => subscription.unsubscribe();
  }, [client, userId, clearWorkspaceData]);

  useEffect(() => {
    if (authMatchesOwner !== true) {
      setLoadState(authMatchesOwner === null ? "loading" : "error");
      return;
    }
    let active = true;
    const current = ++generation.current;
    const isCurrent = () => active && current === generation.current;
    setLoadState((state) => state === "access_denied" ? state : "loading");
    const read = async (before: BrandContractCursor | null) => {
      const page = await listBrandContractCards(client, userId, workspaceId, before);
      return { items: page.contracts, nextCursor: page.nextCursor };
    };
    void refreshDealPages(loadedBoundary.current, read, isCurrent).then(async (page) => {
      if (!page || !isCurrent()) return;
      const linked = initialDealId ? {
        dealId: initialDealId,
        card: page.items.find((row) => row.deal_id === initialDealId)
          ?? await getBrandContractCard(client, userId, workspaceId, initialDealId),
      } : null;
      if (!isCurrent()) return;
      loadedBoundary.current = oldestDealCursor(page.items);
      setContracts(page.items);
      setLinkedLookup(linked);
      setCursor(page.nextCursor);
      setLoadState("ready");
    }).catch((cause: unknown) => {
      if (!isCurrent()) return;
      if (isWorkspaceAccessError(cause)) {
        clearWorkspaceData();
        setLoadState("access_denied");
      } else {
        setLoadState((state) => state === "access_denied" ? state : "error");
      }
    });
    return () => { active = false; };
  }, [client, userId, workspaceId, initialDealId, retry, authMatchesOwner, authEpoch, clearWorkspaceData]);

  useEffect(() => {
    if (authMatchesOwner !== true) return;
    let active = true;
    let scheduledRefresh: number | null = null;
    const refresh = () => {
      scheduledRefresh = null;
      if (!active || document.visibilityState !== "visible") return;
      // Invalidate pending list and pagination responses immediately. The next
      // workspace-scoped read updates both the list and selected lifecycle.
      generation.current += 1;
      setRetry((value) => value + 1);
    };
    const scheduleRefresh = () => {
      if (!active || document.visibilityState !== "visible" || scheduledRefresh !== null) return;
      scheduledRefresh = window.setTimeout(refresh, 160);
    };
    const onVisibilityChange = () => {
      if (document.visibilityState === "visible") scheduleRefresh();
    };
    const unsubscribe = subscribeToMyNotificationChanges(
      client, userId, scheduleRefresh, scheduleRefresh,
    );
    const stopFallbackPoll = startVisibleOnlineRefreshPoll(scheduleRefresh);
    window.addEventListener("focus", scheduleRefresh);
    window.addEventListener("pageshow", scheduleRefresh);
    window.addEventListener("online", scheduleRefresh);
    document.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      active = false;
      if (scheduledRefresh !== null) window.clearTimeout(scheduledRefresh);
      unsubscribe();
      stopFallbackPoll();
      window.removeEventListener("focus", scheduleRefresh);
      window.removeEventListener("pageshow", scheduleRefresh);
      window.removeEventListener("online", scheduleRefresh);
      document.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [client, userId, workspaceId, authMatchesOwner, authEpoch]);

  function retryInitialDealLookup() {
    // The deal may have been committed while the contract list was refreshing
    // or its first read returned before the new draft became visible. Permit
    // the same deep link to resolve again after a fresh workspace-scoped read.
    initialDealHandled.current = null;
    setDeepLinkFailure(false);
    setLoadState("loading");
    setRetry((value) => value + 1);
  }

  useEffect(() => {
    if (!selectedDealId) {
      if (dialogRef.current?.open) dialogRef.current.close();
      return;
    }
    if (!selected) {
      if (loadState === "ready") {
        sessions.current.delete(selectedDealId);
        clearEditor();
      }
      return;
    }
    if (dialogRef.current && !dialogRef.current.open) {
      dialogAuthGeneration.current = authGeneration.current;
      dialogRef.current.showModal();
    }
  }, [selectedDealId, selected, loadState, clearEditor]);

  useEffect(() => {
    if (templateToUse) {
      if (templateUseDialogRef.current && !templateUseDialogRef.current.open) {
        templateDialogAuthGeneration.current = authGeneration.current;
        templateUseDialogRef.current.showModal();
      }
    } else if (templateUseDialogRef.current?.open) {
      templateUseDialogRef.current.close();
    }
  }, [templateToUse, authEpoch]);

  useEffect(() => {
    if (!selected || baseVersion === null || selected.contract_version === baseVersion) return;
    setBaseVersion(selected.contract_version);
    setSchedule(selected.payment_schedule ?? "");
    setAdditionalTerms(selected.additional_terms ?? "");
    setInstallmentEdits(null);
    setSaveFailure(null);
    setSaveNotice("The latest saved draft is loaded. Review it before continuing.");
  }, [selected, baseVersion]);

  useEffect(() => {
    if (authMatchesOwner !== true || !selected) {
      setLifecycleStatus(null);
      setLifecycleFailure(null);
      setSendAttempt(null);
      return;
    }
    let active = true;
    const currentAuthGeneration = authGeneration.current;
    setLifecycleLoading(true);
    setLifecycleFailure(null);
    getDealContractLifecycleStatus(client, userId, selected.deal_id).then((status) => {
      if (active && currentAuthGeneration === authGeneration.current) setLifecycleStatus(status);
    }, () => {
      if (active && currentAuthGeneration === authGeneration.current) {
        setLifecycleStatus(null);
        setLifecycleFailure("Agreement status is unavailable.");
      }
    }).finally(() => {
      if (active && currentAuthGeneration === authGeneration.current) setLifecycleLoading(false);
    });
    return () => { active = false; };
  }, [client, userId, retry, selected?.deal_id, selected?.contract_version,
    selected?.contract_state, authMatchesOwner, authEpoch]);

  useEffect(() => {
    const dealId = selected?.deal_id;
    if (authMatchesOwner !== true || !dealId || !installmentSchedule) return;
    let active = true;
    const requestOwner = authGeneration.current;
    setInstallmentWork(null);
    void runWithOwnerAccess(client, userId, (ownerClient) => listDealDeliverables(ownerClient, dealId))
      .then((items) => {
        if (active && requestOwner === authGeneration.current) setInstallmentWork({ dealId, items });
      }, () => {
        if (active && requestOwner === authGeneration.current) setInstallmentWork({ dealId, items: null });
      });
    return () => { active = false; };
  }, [authMatchesOwner, client, installmentSchedule, retry, selected?.deal_id, userId]);

  const openEditor = useCallback((card: BrandContractCard, template: BrandContractTemplate | null = null) => {
    dialogAuthGeneration.current = authGeneration.current;
    const retryingSameSignature = sendAttempt?.dealId === card.deal_id
      && sendAttempt.version === card.contract_version;
    if (retryingSameSignature) {
      setBrandSignature(sendAttempt.signatureValue);
      setAcceptedConsentKey(sendAttempt.consentKey);
    } else {
      setBrandSignature("");
      setAcceptedConsentKey(null);
      setSendAttempt(null);
    }
    setDeepLinkFailure(false);
    setSelectedDealId(card.deal_id);
    setBaseVersion(card.contract_version);
    setSchedule(template?.payment_schedule ?? card.payment_schedule ?? "");
    setAdditionalTerms(template?.additional_terms ?? card.additional_terms ?? "");
    setInstallmentEdits(null);
    setSaveFailure(null);
    setSaveNotice(template
      ? "Template values copied. Review them and save this private draft to keep the changes."
      : null);
  }, [sendAttempt]);

  useEffect(() => {
    if (!initialDealId) {
      initialDealHandled.current = null;
      return;
    }
    if (initialDealHandled.current === initialDealId || loadState !== "ready"
        || linkedLookup?.dealId !== initialDealId) return;
    initialDealHandled.current = initialDealId;
    if (linkedLookup.card) openEditor(linkedLookup.card);
    else setDeepLinkFailure(true);
  }, [initialDealId, linkedLookup, loadState, openEditor]);

  function openTemplateDraftPicker(template: BrandContractTemplate) {
    templateDialogAuthGeneration.current = authGeneration.current;
    setTemplateToUse(template);
  }

  function applyTemplateToDraft(card: BrandContractCard) {
    const template = templateToUse;
    if (!template || !canEdit(card) || card.campaign_kind !== template.campaign_kind) return;
    templateUseDialogRef.current?.close();
    setTemplateToUse(null);
    openEditor(card, template);
  }

  async function submitDraft(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (authMatchesOwner !== true || !selected || !canEdit(selected)
        || !schedule || baseVersion === null || !saveSession || sendBusy || pendingSend) return;
    const currentAuthGeneration = authGeneration.current;
    const retryingUncertainSave = saveSession.hasPendingResult;
    if (!retryingUncertainSave && !canSavePaymentPlan) return;
    const input = {
      paymentSchedule: schedule,
      additionalTerms,
      paymentInstallments: installments ?? [],
    } satisfies BrandContractDraftInput;
    setSaveBusy(true);
    setSaveFailure(null);
    setSaveNotice(null);
    try {
      if (retryingUncertainSave) await saveSession.retryPending();
      else await saveSession.save(input);
      if (currentAuthGeneration !== authGeneration.current) return;
      setSaveNotice("Draft terms saved. This draft remains private and unsent.");
      setRetry((value) => value + 1);
    } catch (cause) {
      if (currentAuthGeneration !== authGeneration.current) return;
      const code = rpcCode(cause);
      setSaveFailure(saveError(cause));
      if (code === "40001" || code === "55000" || code === "42501") {
        setRetry((value) => value + 1);
      }
    } finally {
      if (currentAuthGeneration === authGeneration.current) setSaveBusy(false);
    }
  }

  async function submitSend() {
    const signatureValue = brandSignature.trim();
    const signatureKind = lifecycleStatus?.signature_kind;
    if (authMatchesOwner !== true || !selected || !lifecycleStatus?.can_send
        || lifecycleStatus.deal_id !== selected.deal_id
        || lifecycleStatus.contract_version !== selected.contract_version
        || !lifecycleStatus.signing_policy_version
        || !lifecycleStatus.terms_sha256 || !savedDraftMatchesForm
        || !signatureKind || !consentKey
        || !signatureValue || Array.from(signatureValue).length > 120
        || !brandConsentAccepted || lifecycleLoading || saveBusy || sendBusy) return;
    const currentAuthGeneration = authGeneration.current;
    const pending = pendingSend ?? {
        dealId: selected.deal_id,
        version: lifecycleStatus.contract_version,
        policyVersion: lifecycleStatus.signing_policy_version,
        termsSha256: lifecycleStatus.terms_sha256,
        signatureKind,
        signatureValue,
        requestId: crypto.randomUUID(),
        consentKey,
      };
    setSendAttempt(pending);
    setSendBusy(true);
    setLifecycleFailure(null);
    setSaveNotice(null);
    try {
      await sendDealContractForCreatorReview(client, {
        expectedUserId: userId, dealId: pending.dealId, expectedVersion: pending.version,
        policyVersion: pending.policyVersion, termsSha256: pending.termsSha256,
        signatureKind: pending.signatureKind, signatureValue: pending.signatureValue,
        consentAccepted: true,
        requestId: pending.requestId,
      });
      if (currentAuthGeneration !== authGeneration.current) return;
      setSendAttempt(null);
      setBrandSignature("");
      setAcceptedConsentKey(null);
      setSaveNotice("Agreement sent to the Creator.");
      setRetry((value) => value + 1);
    } catch (cause) {
      if (currentAuthGeneration !== authGeneration.current) return;
      const code = lifecycleCode(cause);
      if (code === "retryable") {
        const current = await getDealContractLifecycleStatus(client, userId, pending.dealId).catch(() => null);
        if (currentAuthGeneration !== authGeneration.current) return;
        if (current) {
          setLifecycleStatus(current);
          if (contractActionKey(current, "send") !== pending.consentKey) {
            setSendAttempt(null);
            setBrandSignature("");
            setAcceptedConsentKey(null);
            setSaveNotice("We couldn’t confirm your send. Check the current agreement status.");
            setRetry((value) => value + 1);
            return;
          }
        }
      }
      setLifecycleFailure(cause instanceof Error
        ? cause.message : "Agreement sending is unavailable.");
      if (code !== "retryable") {
        setSendAttempt(null);
        setAcceptedConsentKey(null);
        if (code !== "invalid_request") {
          setLifecycleStatus(null);
          setRetry((value) => value + 1);
        }
      }
    } finally {
      if (currentAuthGeneration === authGeneration.current) setSendBusy(false);
    }
  }

  async function loadMore() {
    if (authMatchesOwner !== true || !cursor || loadState === "loading" || loadState === "error"
        || loadState === "more") return;
    const current = generation.current;
    setLoadState("more");
    try {
      const page = await listBrandContractCards(client, userId, workspaceId, cursor);
      if (current !== generation.current) return;
      loadedBoundary.current = oldestDealCursor(page.contracts) ?? loadedBoundary.current;
      setContracts((previous) => {
        const seen = new Set(previous.map((row) => row.deal_id));
        return [...previous, ...page.contracts.filter((row) => !seen.has(row.deal_id))];
      });
      setCursor(page.nextCursor);
      setLoadState("ready");
    } catch (cause) {
      if (current !== generation.current) return;
      if (isWorkspaceAccessError(cause)) {
        clearWorkspaceData();
        setLoadState("access_denied");
      } else {
        setLoadState("more_error");
      }
    }
  }

  const pageFailure = loadState === "error" && contracts.length > 0;
  const searchTerm = contractSearch.trim().toLowerCase();
  const normalizedSearch = searchTerm.startsWith("@") ? searchTerm.slice(1) : searchTerm;
  const visibleContracts = contracts.filter((card) => !searchTerm
    || [card.creator_display_name, card.creator_handle, card.campaign_title]
      .some((value) => value?.toLowerCase().includes(normalizedSearch)));
  if (authMatchesOwner !== true) {
    return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-contracts ${styles.theme}`}>
      <header className="brand-campaigns__header">
        <img src="/cosign-wordmark-aligned.png" alt="Cosign" />
        <span>{brandName}</span>
      </header>
      <main className="brand-contracts__main">
        <WorkspacePageHeading title="Contracts"/>
        <p className="brand-contracts__message" role={authMatchesOwner === null ? "status" : "alert"}>
          {authMatchesOwner === null
            ? "Checking your Brand workspace access…"
            : "Your signed-in account changed. Sign in with the Brand account that owns this workspace to continue."}
        </p>
      </main>
      <DeskNavigation role="brand" current="Contracts" workspaceId={workspaceId} identityName={brandName}
        ready={{ Desk: deskReady, Campaigns: campaignsReady, Creators: creatorsReady,
          Contracts: true, Inbox: inboxReady }}/>
    </div>;
  }
  return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-contracts ${styles.theme}`}>
    <header className="brand-campaigns__header">
      <img src="/cosign-wordmark-aligned.png" alt="Cosign" />
      <span>{brandName}</span>
    </header>
    <main className="brand-contracts__main">
      <WorkspacePageHeading title="Contracts" actions={contracts.length > 0 &&
        <div className="brand-contracts__list-tools">
          <label className="brand-contracts__search-label" htmlFor="brand-contract-search">
            Search loaded agreements by Creator or campaign
          </label>
          <div className="brand-contracts__search-field">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor"
              strokeWidth="1.8" strokeLinecap="round" aria-hidden="true">
              <circle cx="10.8" cy="10.8" r="6.8" />
              <path d="m16 16 4.5 4.5" />
            </svg>
            <input ref={contractSearchRef} id="brand-contract-search" type="search"
              maxLength={120} aria-describedby="brand-contract-search-count"
              placeholder="Creator or campaign"
              value={contractSearch} onChange={(event) => setContractSearch(event.target.value)} />
          </div>
          <span id="brand-contract-search-count">{searchTerm
            ? `${visibleContracts.length} of ${contracts.length} loaded`
            : `${contracts.length} loaded`}</span>
        </div>}/>
      {billingReady && <div className="brand-contracts__billing">
        <BrandBillingTrigger appearance={appearance}/>
      </div>}
      <section className="brand-contracts__accepted" aria-labelledby="brand-contracts-accepted-title">
        <h2 id="brand-contracts-accepted-title">Agreements</h2>
      </section>
      {pageFailure && <div className="brand-contracts__message" role="alert">
        <p>Couldn’t refresh agreements. Showing the contracts already loaded.</p>
        <button type="button" onClick={() => {
          setLoadState("loading");
          setRetry((value) => value + 1);
        }}>Retry refresh</button>
      </div>}
      {deepLinkFailure && <div className="brand-contracts__message" role="status">
        <p>That agreement isn’t available in this Brand workspace yet.</p>
        <button type="button" onClick={retryInitialDealLookup}>
          Retry loading agreement
        </button>
      </div>}
      {loadState === "loading" && contracts.length > 0 &&
        <p className="brand-contracts__message" role="status">Updating agreement status…</p>}
      {loadState === "loading" && contracts.length === 0 &&
        <p className="brand-contracts__message" role="status">Loading contracts…</p>}
      {loadState === "error" && contracts.length === 0 &&
        <div className="brand-contracts__message" role="alert">
          <p>Couldn’t load agreements. Check your connection and try again.</p>
          <button type="button" onClick={() => {
            setLoadState("loading");
            setRetry((value) => value + 1);
          }}>Try again</button>
        </div>}
      {loadState === "access_denied" && <div className="brand-contracts__message" role="alert">
        <p>Agreements are no longer available in this workspace.</p>
        <button type="button" onClick={() => setRetry((value) => value + 1)}>Check access again</button>
      </div>}
      {loadState === "ready" && contracts.length === 0 &&
        <div className="brand-contracts__empty">
          <h2>No agreements yet</h2>
          <p>Agreements appear here when a Creator joins a campaign or accepts a Brand offer.</p>
        </div>}
      {contracts.length > 0 && (visibleContracts.length > 0
        ? <section className="brand-contracts__list" aria-label="Creator agreements"
          aria-busy={loadState === "loading" || loadState === "more"}>
        {visibleContracts.map((card) => <article className="brand-contracts__card" key={card.deal_id}>
          <header className="brand-contracts__card-header">
            <span className={"brand-contracts__category-chip brand-contracts__category-chip--" + card.campaign_kind}>
              {kindLabels[card.campaign_kind]}
            </span>
            <span className={`brand-contracts__status brand-contracts__status--${card.contract_state}`}>
              {contractStatus(card)}
            </span>
            <h2>{card.campaign_title || (kindLabels[card.campaign_kind] + " partnership")}</h2>
            <p className="brand-contracts__subtitle">
              {card.creator_display_name} · @{card.creator_handle}
            </p>
          </header>
          <div className="brand-contracts__card-body">
            <div className="brand-contracts__details">
              <div className="brand-contracts__progress" aria-label="Work and payment status">
                <span className="brand-contracts__progress-label">Work and payment status</span>
                <strong>{dealStagePresentation[card.deal_stage].label}</strong>
                {dealStagePresentation[card.deal_stage].detail &&
                  <p>{dealStagePresentation[card.deal_stage].detail}</p>}
              </div>
              <dl className="brand-contracts__facts" aria-label="Agreement terms">
                <div>
                  <dt>Flat fee</dt>
                  <dd>{amount(card.flat_pay_minor, card.currency_code)}</dd>
                </div>
                <div>
                  <dt>Due date</dt>
                  <dd>{deadline(card.due_at)}</dd>
                </div>
                {card.payment_schedule && <div>
                  <dt>Payment schedule</dt>
                  <dd>{scheduleOptions.find((option) => option.value === card.payment_schedule)?.label
                    ?? card.payment_schedule}</dd>
                </div>}
                {card.commission_terms && <div>
                  <dt>Commission</dt>
                  <dd>{card.commission_terms}</dd>
                </div>}
              </dl>
            </div>
            <div className="brand-contracts__footer">
              {(card.contract_state === "signed" || card.contract_state === "completed_archive") && <a
                href={`/agreements/${encodeURIComponent(card.deal_id)}/${card.contract_version}`}
                target="_blank" rel="noopener noreferrer">
                Open signed copy <span aria-hidden="true">↗</span>
              </a>}
              {inboxReady && <a
                href={`/brand/inbox/${encodeURIComponent(card.deal_id)}?workspace=${encodeURIComponent(workspaceId)}`}
                aria-label={`Open deal workspace with ${card.creator_display_name}`}>
                Open deal workspace
              </a>}
              <button type="button" onClick={() => openEditor(card)}
                aria-label={contractActionLabel(card) + " for " +
                  card.creator_display_name + ", " + (card.campaign_title || "campaign")}>
                {contractActionLabel(card)}
              </button>
            </div>
          </div>
        </article>)}
      </section>
        : <div className="brand-contracts__empty brand-contracts__search-empty" role="status">
          <h2>No loaded contracts match this search</h2>
          <button type="button" onClick={() => {
            setContractSearch("");
            contractSearchRef.current?.focus();
          }}>Clear search</button>
        </div>)}
      {cursor && <>
        {loadState === "more_error" && <p className="brand-contracts__legal-note"
          id="brand-contracts-more-error" role="alert">Couldn’t load more agreements.</p>}
        <button type="button" className="brand-contracts__more"
          aria-label={loadState === "more_error" ? "Retry loading more agreements" : "Load more agreements"}
          aria-describedby={loadState === "more_error" ? "brand-contracts-more-error" : undefined}
          disabled={loadState === "loading" || loadState === "error" || loadState === "more"}
          onClick={() => void loadMore()}>
          {loadState === "more" ? "Loading more…" : loadState === "more_error"
            ? "Retry loading more agreements" : "Load more agreements"}
        </button>
      </>}
      {loadState !== "access_denied" && <BrandContractTemplatePanel workspaceId={workspaceId} userId={userId}
        onUse={openTemplateDraftPicker}/>}
    </main>
    <DeskNavigation role="brand" current="Contracts" workspaceId={workspaceId} identityName={brandName}
      ready={{ Desk: deskReady, Campaigns: campaignsReady, Creators: creatorsReady,
        Contracts: true, Inbox: inboxReady }}/>
    <dialog ref={templateUseDialogRef} className="brand-contracts__sheet"
      aria-labelledby="brand-template-use-title"
      onClose={() => {
        if (templateDialogAuthGeneration.current === authGeneration.current) setTemplateToUse(null);
      }}>
      {templateToUse && <>
        <button className="brand-contracts__close" type="button"
          aria-label="Close choose draft dialog" onClick={() => {
            templateUseDialogRef.current?.close();
            setTemplateToUse(null);
          }}>×</button>
        <p className={`brand-contracts__category-chip brand-contracts__category-chip--${templateToUse.campaign_kind}`}>
          {kindLabels[templateToUse.campaign_kind]}
        </p>
        <h2 id="brand-template-use-title">Choose an unsent draft</h2>
        <p className="brand-contracts__subtitle">
          “{templateToUse.name}” copies only its payment schedule and extra notes. Review and save before anything changes.
        </p>
        <div className="brand-contract-template-picker" role="list" aria-label="Editable unsent drafts">
          {contracts.filter((card) => canEdit(card)
            && card.campaign_kind === templateToUse.campaign_kind).map((card) =>
            <article className="brand-contract-template-picker__row" role="listitem" key={card.deal_id}>
              <div>
                <strong>{card.campaign_title || (kindLabels[card.campaign_kind] + " partnership")}</strong>
                <span>{card.creator_display_name} · @{card.creator_handle}</span>
              </div>
              <button type="button" onClick={() => applyTemplateToDraft(card)}>Review draft</button>
            </article>)}
        </div>
        {loadState === "loading" && contracts.length === 0 &&
          <p className="brand-contracts__legal-note" role="status">Loading agreements…</p>}
        {loadState === "error" && contracts.length === 0 &&
          <div className="brand-contracts__message" role="alert">
            <p>Agreements couldn’t load. Retry before choosing a draft.</p>
            <button type="button" onClick={() => {
              setLoadState("loading");
              setRetry((value) => value + 1);
            }}>Retry loading agreements</button>
          </div>}
        {loadState === "error" && contracts.length > 0 &&
          <p className="brand-contracts__legal-note" role="status">
            Couldn’t refresh agreements. Showing the loaded drafts.
          </p>}
        {loadState !== "loading" && loadState !== "error" && !contracts.some((card) => canEdit(card)
          && card.campaign_kind === templateToUse.campaign_kind) &&
          <p className="brand-contract-templates__empty">
            No editable {kindLabels[templateToUse.campaign_kind]} draft in the agreements loaded so far.
          </p>}
        {cursor && <button type="button" className="brand-contracts__more"
          aria-label={loadState === "more_error" ? "Retry loading more agreements" : "Load more agreements"}
          aria-describedby={loadState === "more_error" ? "brand-contracts-more-picker-error" : undefined}
          disabled={loadState === "loading" || loadState === "error" || loadState === "more"}
          onClick={() => void loadMore()}>
          {loadState === "more" ? "Loading more agreements…" : loadState === "more_error"
            ? "Retry loading more agreements" : "Load more agreements"}
        </button>}
        {cursor && loadState === "more_error" && <p className="brand-contracts__legal-note"
          id="brand-contracts-more-picker-error" role="alert">Couldn’t load more agreements.</p>}
      </>}
    </dialog>
      {selected && <dialog ref={dialogRef} className="brand-contracts__sheet"
      aria-labelledby="brand-contract-editor-title"
      aria-describedby="brand-contract-editor-description brand-contract-editor-privacy"
      onClose={() => {
        if (dialogAuthGeneration.current === authGeneration.current) setSelectedDealId(null);
      }}
      onCancel={() => setSelectedDealId(null)}>
      <button className="brand-contracts__close" type="button"
        aria-label="Close contract editor" onClick={() => dialogRef.current?.close()}>
        ×
      </button>
      <p className={"brand-contracts__category-chip brand-contracts__category-chip--" + selected.campaign_kind}>
        {kindLabels[selected.campaign_kind]}
      </p>
      <h2 id="brand-contract-editor-title">
        {selected.campaign_title || (kindLabels[selected.campaign_kind] + " partnership")}
      </h2>
      <p id="brand-contract-editor-description" className="brand-contracts__subtitle">
        {selected.creator_display_name} · @{selected.creator_handle}
      </p>
      <div id="brand-contract-editor-privacy" className="brand-contracts__privacy-note" role="note">
        {contractReadOnlySummary(selected)}
      </div>
      <form onSubmit={(event) => void submitDraft(event)}>
        <section className="brand-contracts__terms" aria-labelledby="brand-contract-terms-title">
          <details className="brand-contracts__campaign-terms">
            <summary id="brand-contract-terms-title">
              <span>Accepted campaign terms</span>
              <small>These remain unchanged</small>
            </summary>
            <dl>
              <div><dt>Flat fee</dt><dd>{amount(selected.flat_pay_minor, selected.currency_code)}</dd></div>
              <div><dt>Commission</dt><dd>{selected.commission_terms || "Not set on the campaign"}</dd></div>
              <div><dt>Videos and deliverables</dt><dd>{selected.deliverables_summary || "Not set on the campaign"}</dd></div>
              <div><dt>Term</dt><dd>Due {deadline(selected.due_at)}</dd></div>
              {lifecycleMatchesSelected && campaignAccountRequirementRows(lifecycleStatus?.commercial_terms)
                .map(([label, value]) => <div key={label}><dt>{label}</dt><dd>{value}</dd></div>)}
            </dl>
            <p>Compensation and deliverables stay pinned to the accepted campaign version.</p>
          </details>
          <label htmlFor="brand-contract-schedule">Payment schedule</label>
          <select id="brand-contract-schedule" required value={schedule}
            disabled={!canEdit(selected) || saveBusy || sendBusy || !!pendingSend
              || !!saveSession?.hasPendingResult}
            onChange={(event) => {
              setSchedule(event.target.value as ContractPaymentSchedule | "");
              setSaveNotice(null);
            }}>
            <option value="">Choose a schedule</option>
            {scheduleOptions.map((option) =>
              <option key={option.value} value={option.value}>{option.label}</option>)}
          </select>
          {renderInstallmentPlan()}
          <div className={styles.fieldHeading}>
            <label htmlFor="brand-contract-additional-terms">Additional notes</label>
            <span id="brand-contract-additional-terms-count" className={styles.characterCount}>
              {additionalTerms.length} / 5,000 characters
            </span>
          </div>
          <textarea id="brand-contract-additional-terms" maxLength={5000} rows={5}
            aria-describedby="brand-contract-additional-terms-count"
            value={additionalTerms} disabled={!canEdit(selected) || saveBusy || sendBusy || !!pendingSend
              || !!saveSession?.hasPendingResult}
            onChange={(event) => {
              setAdditionalTerms(event.target.value);
              setSaveNotice(null);
            }} />
        </section>
        {saveFailure && <p className="brand-contracts__save-error" role="alert">{saveFailure}</p>}
        {saveNotice && <p className="brand-contracts__save-notice" role="status">{saveNotice}</p>}
        {lifecycleStatus?.can_send && consentKey && lifecycleStatus.signature_kind &&
          <fieldset className="brand-contracts__signature" disabled={lifecycleLoading || sendBusy || !!pendingSend}>
            <legend>Sign this agreement</legend>
            <p>Your signature is recorded with these exact terms. The Creator reviews and signs next.</p>
            <label htmlFor="brand-contract-signature">
              {lifecycleStatus.signature_kind === "initials" ? "Initials" : "Full name"}
            </label>
            <input id="brand-contract-signature" type="text" maxLength={120}
              autoComplete={lifecycleStatus.signature_kind === "typed_name" ? "name" : "off"}
              value={brandSignature} onChange={(event) => setBrandSignature(event.target.value)}
              onKeyDown={(event) => {
                if (event.key === "Enter") event.preventDefault();
              }}
              aria-describedby="brand-contract-signature-help" />
            <span id="brand-contract-signature-help" className="brand-contracts__legal-note">
              Use the name or initials of the person authorized to sign for this Brand.
            </span>
            <label className="brand-contracts__signature-consent">
              <input type="checkbox" checked={brandConsentAccepted}
                onChange={(event) => setAcceptedConsentKey(event.target.checked ? consentKey : null)} />
              <span>{lifecycleStatus.consent_statement}</span>
            </label>
            {pendingSend && <p className="brand-contracts__legal-note" role="status">
              Retrying with the same signature and request.
            </p>}
          </fieldset>}
        {canEdit(selected) && <>
          <div className="brand-contracts__actions">
            <button className="brand-contracts__save" type="submit"
              disabled={!schedule || saveBusy || baseVersion === null || sendBusy || !!pendingSend
                || (!saveSession?.hasPendingResult && !canSavePaymentPlan)}>
              {saveBusy ? "Saving…" : saveSession?.hasPendingResult
                ? "Retry same save" : "Save draft"}
            </button>
            {lifecycleStatus?.can_send && consentKey
              && lifecycleStatus.signing_policy_version && lifecycleStatus.terms_sha256 &&
              <button className="brand-contracts__send" type="button"
                disabled={lifecycleLoading || sendBusy || saveBusy || !savedDraftMatchesForm
                  || !brandSignature.trim() || Array.from(brandSignature.trim()).length > 120
                  || !brandConsentAccepted}
                aria-describedby={!savedDraftMatchesForm
                  ? "brand-contract-send-requirement" : undefined}
                onClick={() => void submitSend()}>
                {sendBusy ? "Sending…" : pendingSend ? "Retry signature and send" : "Sign and send to Creator"}
              </button>}
          </div>
          {!savedDraftMatchesForm && lifecycleStatus?.can_send && lifecycleMatchesSelected
            && <p id="brand-contract-send-requirement" className="brand-contracts__legal-note">
              Save draft changes before sending.
            </p>}
          {lifecycleFailure && <div className="brand-contracts__message" role="alert">
            <p>{lifecycleFailure}</p>
            <button type="button" disabled={lifecycleLoading || sendBusy}
              onClick={() => setRetry((value) => value + 1)}>
              Refresh agreement status
            </button>
          </div>}
          {lifecycleStatus?.can_send && lifecycleMatchesSelected
            && (!lifecycleStatus.signing_policy_version || !lifecycleStatus.terms_sha256)
            && <p className="brand-contracts__legal-note" role="status">
              Agreement sending is unavailable.
            </p>}
          {lifecycleLoading ? <p className="brand-contracts__legal-note" role="status">
            Checking agreement status…
          </p> : !lifecycleFailure && !lifecycleStatus?.can_send && !lifecycleLoading && <p className="brand-contracts__legal-note">
            {agreementSendBlocker(lifecycleStatus)}
          </p>}
        </>}
      </form>
    </dialog>}
  </div>;
}
