"use client";

import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { CampaignDraftSaveSession } from "@/lib/campaign-draft-save";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { BrandBillingTrigger } from "@/components/brand/brand-billing";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { formatMinorCurrency } from "@/lib/money-format.mjs";
import { BrandContractTemplatePanel } from "@/components/brand/brand-contract-template-panel";
import {
  listBrandContractCards,
  saveBrandContractDraftTerms,
  type BrandContractCard,
  type BrandContractCursor,
  type BrandContractDraftInput,
  type BrandContractTemplate,
  type ContractPaymentSchedule,
} from "@/lib/supabase/brand-contracts";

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

type LoadState = "loading" | "ready" | "error" | "more" | "more_error";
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

function contractStatus(card: BrandContractCard): string {
  if (card.contract_state === "draft_generated") return "Unsent draft";
  const labels: Record<string, string> = {
    brand_review: "Brand review", sent: "Sent to Creator",
    creator_review: "Creator review", negotiating: "In discussion",
    superseded: "Superseded", signed: "Signed", withdrawn_pre_start: "Withdrawn",
    voided: "Voided", completed_archive: "Archived",
  };
  return labels[card.contract_state] ?? "Draft";
}

function rpcCode(cause: unknown): string | null {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" ? cause.code : null;
}

function saveError(cause: unknown): string {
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

export function BrandContracts({ workspaceId, brandName, campaignsReady = false,
  creatorsReady = false, inboxReady = false, billingReady = false,
  appearance = "system", deskReady = false }: {
  workspaceId: string;
  brandName: string;
  campaignsReady?: boolean;
  creatorsReady?: boolean;
  inboxReady?: boolean;
  billingReady?: boolean;
  appearance?: "light" | "dark" | "system";
  deskReady?: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [contracts, setContracts] = useState<BrandContractCard[]>([]);
  const [cursor, setCursor] = useState<BrandContractCursor | null>(null);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [retry, setRetry] = useState(0);
  const generation = useRef(0);
  const [selectedDealId, setSelectedDealId] = useState<string | null>(null);
  const selected = contracts.find((row) => row.deal_id === selectedDealId) ?? null;
  const [baseVersion, setBaseVersion] = useState<number | null>(null);
  const [schedule, setSchedule] = useState<ContractPaymentSchedule | "">("");
  const [additionalTerms, setAdditionalTerms] = useState("");
  const [saveBusy, setSaveBusy] = useState(false);
  const [saveNotice, setSaveNotice] = useState<string | null>(null);
  const [saveFailure, setSaveFailure] = useState<string | null>(null);
  const dialogRef = useRef<HTMLDialogElement>(null);
  const templateUseDialogRef = useRef<HTMLDialogElement>(null);
  const [templateToUse, setTemplateToUse] = useState<BrandContractTemplate | null>(null);
  const sessions = useRef(new Map<string, { version: number; session: SaveSession }>());

  function getSession(dealId: string, version: number): SaveSession {
    const existing = sessions.current.get(dealId);
    if (existing?.version === version) return existing.session;
    const session = new CampaignDraftSaveSession<BrandContractDraftInput>(
      version,
      (attempt) => saveBrandContractDraftTerms(
        client, dealId, attempt.expectedVersion, attempt.requestId, attempt.input,
      ),
    );
    sessions.current.set(dealId, { version, session });
    return session;
  }

  const saveSession = useMemo(() => selected && baseVersion !== null
    ? getSession(selected.deal_id, baseVersion) : null,
  [selected?.deal_id, baseVersion, client]);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    listBrandContractCards(client, workspaceId).then((page) => {
      if (!active || current !== generation.current) return;
      setContracts(page.contracts);
      setCursor(page.nextCursor);
      setLoadState("ready");
    }, () => {
      if (active && current === generation.current) setLoadState("error");
    });
    return () => { active = false; };
  }, [client, workspaceId, retry]);

  useEffect(() => {
    if (!selectedDealId) {
      if (dialogRef.current?.open) dialogRef.current.close();
      return;
    }
    if (!selected) {
      if (loadState === "ready") setSelectedDealId(null);
      return;
    }
    if (dialogRef.current && !dialogRef.current.open) dialogRef.current.showModal();
  }, [selectedDealId, selected, loadState]);

  useEffect(() => {
    if (templateToUse) {
      if (templateUseDialogRef.current && !templateUseDialogRef.current.open) {
        templateUseDialogRef.current.showModal();
      }
    } else if (templateUseDialogRef.current?.open) {
      templateUseDialogRef.current.close();
    }
  }, [templateToUse]);

  useEffect(() => {
    if (!selected || baseVersion === null || selected.contract_version === baseVersion) return;
    setBaseVersion(selected.contract_version);
    setSchedule(selected.payment_schedule ?? "");
    setAdditionalTerms(selected.additional_terms ?? "");
    setSaveFailure(null);
    setSaveNotice("The latest saved draft is loaded. Review it before continuing.");
  }, [selected, baseVersion]);

  function openEditor(card: BrandContractCard, template: BrandContractTemplate | null = null) {
    setSelectedDealId(card.deal_id);
    setBaseVersion(card.contract_version);
    setSchedule(template?.payment_schedule ?? card.payment_schedule ?? "");
    setAdditionalTerms(template?.additional_terms ?? card.additional_terms ?? "");
    setSaveFailure(null);
    setSaveNotice(template
      ? "Template values copied. Review them and save this private draft to keep the changes."
      : null);
  }

  function openTemplateDraftPicker(template: BrandContractTemplate) {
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
    if (!selected || !canEdit(selected) || !schedule || baseVersion === null || !saveSession) return;
    const retryingUncertainSave = saveSession.hasPendingResult;
    const input = {
      paymentSchedule: schedule,
      additionalTerms,
    } satisfies BrandContractDraftInput;
    setSaveBusy(true);
    setSaveFailure(null);
    setSaveNotice(null);
    try {
      if (retryingUncertainSave) await saveSession.retryPending();
      else await saveSession.save(input);
      setSaveNotice("Draft terms saved. This draft remains private and unsent.");
      setRetry((value) => value + 1);
    } catch (cause) {
      const code = rpcCode(cause);
      setSaveFailure(saveError(cause));
      if (code === "40001" || code === "55000" || code === "42501") {
        setRetry((value) => value + 1);
      }
    } finally {
      setSaveBusy(false);
    }
  }

  async function loadMore() {
    if (!cursor || loadState === "more") return;
    const current = generation.current;
    setLoadState("more");
    try {
      const page = await listBrandContractCards(client, workspaceId, cursor);
      if (current !== generation.current) return;
      setContracts((previous) => {
        const seen = new Set(previous.map((row) => row.deal_id));
        return [...previous, ...page.contracts.filter((row) => !seen.has(row.deal_id))];
      });
      setCursor(page.nextCursor);
      setLoadState("ready");
    } catch {
      if (current === generation.current) setLoadState("more_error");
    }
  }

  const pageFailure = loadState === "error" && contracts.length > 0;
  return <div className={`role-desk role-desk--brand role-desk--${appearance} brand-contracts`}>
    <header className="brand-campaigns__header">
      <img src="/cosign-wordmark.png" alt="Cosign" />
      <span>{brandName}</span>
    </header>
    <main className="brand-contracts__main">
      <p className="brand-contracts__eyebrow">Brand workspace</p>
      <h1>Contracts</h1>
      <p className="brand-contracts__lede">
        Review accepted work and prepare private draft terms.
      </p>
      {billingReady && <div className="brand-contracts__billing">
        <BrandBillingTrigger appearance={appearance}/>
      </div>}
      <BrandContractTemplatePanel workspaceId={workspaceId} onUse={openTemplateDraftPicker}/>
      <section className="brand-contracts__accepted" aria-labelledby="brand-contracts-accepted-title">
        <h2 id="brand-contracts-accepted-title">Accepted work</h2>
      </section>
      {pageFailure && <div className="brand-contracts__message" role="alert">
        <p>The contract list could not refresh.</p>
        <button type="button" onClick={() => {
          setLoadState("loading");
          setRetry((value) => value + 1);
        }}>Try again</button>
      </div>}
      {loadState === "loading" && contracts.length === 0 &&
        <p className="brand-contracts__message" role="status">Loading contracts…</p>}
      {loadState === "error" && contracts.length === 0 &&
        <div className="brand-contracts__message" role="alert">
          <p>Contracts could not load.</p>
          <button type="button" onClick={() => {
            setLoadState("loading");
            setRetry((value) => value + 1);
          }}>Try again</button>
        </div>}
      {loadState !== "loading" && loadState !== "error" && contracts.length === 0 &&
        <div className="brand-contracts__empty">
          <h2>No accepted work yet</h2>
          <p>Contracts appear here after a Creator accepts a campaign application or Brand outreach.</p>
        </div>}
      {contracts.length > 0 && <section className="brand-contracts__list"
        aria-label="Creator contracts">
        {contracts.map((card) => <article className="brand-contracts__card" key={card.deal_id}>
          <div className={"brand-contracts__category brand-contracts__category--" + card.campaign_kind}>
            <span>{kindLabels[card.campaign_kind]}</span>
            <span>{contractStatus(card)}</span>
          </div>
          <div className="brand-contracts__card-body">
            <h2>{card.campaign_title || (kindLabels[card.campaign_kind] + " partnership")}</h2>
            <p className="brand-contracts__subtitle">
              {card.creator_display_name} · @{card.creator_handle}
            </p>
            <p className="brand-contracts__summary">
              {amount(card.flat_pay_minor, card.currency_code)}
              {card.commission_terms ? " · " + card.commission_terms : ""}
            </p>
            {card.payment_schedule && <p className="brand-contracts__summary">
              Payment schedule: {scheduleOptions.find((option) =>
                option.value === card.payment_schedule)?.label ?? card.payment_schedule}
            </p>}
            <div className="brand-contracts__footer">
              <span>Due {deadline(card.due_at)}</span>
              <button type="button" onClick={() => openEditor(card)}
                disabled={!canEdit(card)}
                aria-label={(canEdit(card) ? "Edit" : "View") + " draft for " +
                  card.creator_display_name + ", " + (card.campaign_title || "campaign")}>
                {canEdit(card) ? "Edit" : "Unavailable"}
              </button>
            </div>
          </div>
        </article>)}
      </section>}
      {cursor && <button type="button" className="brand-contracts__more"
        disabled={loadState === "more"} onClick={() => void loadMore()}>
        {loadState === "more" ? "Loading more…" : loadState === "more_error"
          ? "Retry loading more" : "Load more"}
      </button>}
    </main>
    <DeskNavigation role="brand" current="Contracts" workspaceId={workspaceId}
      ready={{ Desk: deskReady, Campaigns: campaignsReady, Creators: creatorsReady,
        Contracts: true, Inbox: inboxReady }}/>
    <dialog ref={templateUseDialogRef} className="brand-contracts__sheet"
      aria-labelledby="brand-template-use-title"
      onClose={() => setTemplateToUse(null)}>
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
        {!contracts.some((card) => canEdit(card)
          && card.campaign_kind === templateToUse.campaign_kind) &&
          <p className="brand-contract-templates__empty">
            No editable {kindLabels[templateToUse.campaign_kind]} drafts are loaded yet.
          </p>}
        {cursor && <button type="button" className="brand-contracts__more"
          disabled={loadState === "more"} onClick={() => void loadMore()}>
          {loadState === "more" ? "Loading accepted work…" : loadState === "more_error"
            ? "Retry loading accepted work" : "Load more accepted work"}
        </button>}
      </>}
    </dialog>
      {selected && <dialog ref={dialogRef} className="brand-contracts__sheet"
      aria-labelledby="brand-contract-editor-title"
      onClose={() => setSelectedDealId(null)}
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
      <p className="brand-contracts__subtitle">
        Draft for {selected.creator_display_name} · @{selected.creator_handle}
      </p>
      <div className="brand-contracts__privacy-note" role="note">
        Unsent draft. It is not a signed contract and these terms have not been shared with the Creator.
      </div>
      <form onSubmit={(event) => void submitDraft(event)}>
        <section className="brand-contracts__terms" aria-labelledby="brand-contract-terms-title">
          <h3 id="brand-contract-terms-title">Terms</h3>
          <dl>
            <div><dt>Flat fee</dt><dd>{amount(selected.flat_pay_minor, selected.currency_code)}</dd></div>
            <div><dt>Commission</dt><dd>{selected.commission_terms || "Not set on the campaign"}</dd></div>
            <div><dt>Videos and deliverables</dt><dd>{selected.deliverables_summary || "Not set on the campaign"}</dd></div>
            <div><dt>Term</dt><dd>Due {deadline(selected.due_at)}</dd></div>
          </dl>
          <p>Compensation and deliverables stay pinned to the accepted campaign version.</p>
          <label htmlFor="brand-contract-schedule">Payment schedule</label>
          <select id="brand-contract-schedule" required value={schedule}
            disabled={!canEdit(selected) || saveBusy || !!saveSession?.hasPendingResult}
            onChange={(event) => setSchedule(event.target.value as ContractPaymentSchedule | "")}>
            <option value="">Choose a schedule</option>
            {scheduleOptions.map((option) =>
              <option key={option.value} value={option.value}>{option.label}</option>)}
          </select>
          <label htmlFor="brand-contract-additional-terms">
            Anything else the Creator should know
          </label>
          <textarea id="brand-contract-additional-terms" maxLength={5000} rows={5}
            value={additionalTerms} disabled={!canEdit(selected) || saveBusy
              || !!saveSession?.hasPendingResult}
            onChange={(event) => setAdditionalTerms(event.target.value)} />
          <p className="brand-contracts__field-help">
            Saved privately for Brand review. The Creator cannot see this draft yet.
          </p>
        </section>
        {saveFailure && <p className="brand-contracts__save-error" role="alert">{saveFailure}</p>}
        {saveNotice && <p className="brand-contracts__save-notice" role="status">{saveNotice}</p>}
        <div className="brand-contracts__actions">
          <button className="brand-contracts__save" type="submit"
            disabled={!canEdit(selected) || !schedule || saveBusy || baseVersion === null}>
            {saveBusy ? "Saving…" : saveSession?.hasPendingResult
              ? "Retry same save" : "Save draft"}
          </button>
          <button className="brand-contracts__send" type="button" disabled
            title="Sending requires an approved legal template and review">
            Send for signature
          </button>
        </div>
        <p className="brand-contracts__legal-note">
          Sending and signatures are unavailable until the contract template and legal review are approved.
        </p>
      </form>
    </dialog>}
  </div>;
}
