"use client";

import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import styles from "./brand-contract-template-panel.module.css";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  BrandContractTemplateSaveSession,
  listBrandContractTemplates,
  saveBrandContractTemplate,
  type BrandContractTemplate,
  type BrandContractTemplateCursor,
  type BrandContractTemplateInput,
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
type TemplateEditor = {
  template: BrandContractTemplate | null;
  name: string;
  campaignKind: BrandContractTemplate["campaign_kind"];
  paymentSchedule: ContractPaymentSchedule | "";
  additionalTerms: string;
};

function rpcCode(cause: unknown): string | null {
  return typeof cause === "object" && cause !== null && "code" in cause
    && typeof cause.code === "string" ? cause.code : null;
}

function saveError(cause: unknown): string {
  switch (rpcCode(cause)) {
    case "28000": return "Your session expired. Sign in again, then reopen templates.";
    case "22023": return "Check the name, payment schedule, and 5,000-character extra-terms limit.";
    case "23505": return "A template with this name and category already exists, or this save conflicts with an earlier request.";
    case "40001": return "This template changed in another session. Close and reopen it to load the latest version.";
    case "42501": return "This Brand workspace or template is no longer available.";
    default: return "The save could not be confirmed. Retry the same save to check its result.";
  }
}

function scheduleLabel(value: ContractPaymentSchedule): string {
  return scheduleOptions.find((option) => option.value === value)?.label ?? value;
}

export function BrandContractTemplatePanel({ workspaceId, userId, onUse }: {
  workspaceId: string;
  userId: string;
  onUse: (template: BrandContractTemplate) => void;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [templates, setTemplates] = useState<BrandContractTemplate[]>([]);
  const [cursor, setCursor] = useState<BrandContractTemplateCursor | null>(null);
  const [loadState, setLoadState] = useState<LoadState>("loading");
  const [retry, setRetry] = useState(0);
  const generation = useRef(0);
  const [editor, setEditor] = useState<TemplateEditor | null>(null);
  const [saveBusy, setSaveBusy] = useState(false);
  const [saveFailure, setSaveFailure] = useState<string | null>(null);
  const dialogRef = useRef<HTMLDialogElement>(null);
  const sessionRef = useRef<BrandContractTemplateSaveSession | null>(null);
  const kindId = editor?.template?.template_id ?? "new";

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    listBrandContractTemplates(client, userId, workspaceId).then((page) => {
      if (!active || current !== generation.current) return;
      setTemplates(page.templates);
      setCursor(page.nextCursor);
      setLoadState("ready");
    }, () => {
      if (active && current === generation.current) setLoadState("error");
    });
    return () => { active = false; };
  }, [client, userId, workspaceId, retry]);

  useEffect(() => {
    if (editor) {
      if (dialogRef.current && !dialogRef.current.open) dialogRef.current.showModal();
    } else if (dialogRef.current?.open) {
      dialogRef.current.close();
    }
  }, [editor]);

  function openEditor(template: BrandContractTemplate | null) {
    sessionRef.current = new BrandContractTemplateSaveSession(
      template?.template_id ?? null,
      template?.version ?? 0,
      (attempt) => saveBrandContractTemplate(client, userId, workspaceId, attempt),
    );
    setSaveFailure(null);
    setEditor(template ? {
      template,
      name: template.name,
      campaignKind: template.campaign_kind,
      paymentSchedule: template.payment_schedule,
      additionalTerms: template.additional_terms ?? "",
    } : {
      template: null,
      name: "",
      campaignKind: "tiktok_shop",
      paymentSchedule: "",
      additionalTerms: "",
    });
  }

  function closeEditor() {
    if (sessionRef.current?.hasPendingResult || saveBusy) return;
    setEditor(null);
    setSaveFailure(null);
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!editor || !editor.paymentSchedule || saveBusy) return;
    const session = sessionRef.current;
    if (!session) return;
    const input: BrandContractTemplateInput = {
      name: editor.name.trim(),
      campaignKind: editor.campaignKind,
      paymentSchedule: editor.paymentSchedule,
      additionalTerms: editor.additionalTerms,
    };
    setSaveBusy(true);
    setSaveFailure(null);
    try {
      const saved = session.hasPendingResult
        ? await session.retryPending()
        : await session.save(input);
      setTemplates((current) => [saved, ...current.filter((row) => row.template_id !== saved.template_id)]);
      setCursor(null);
      setRetry((value) => value + 1);
      setEditor(null);
    } catch (cause) {
      setSaveFailure(saveError(cause));
      if (["40001", "42501", "55000"].includes(rpcCode(cause) ?? "")) {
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
      const page = await listBrandContractTemplates(client, userId, workspaceId, cursor);
      if (current !== generation.current) return;
      setTemplates((previous) => {
        const seen = new Set(previous.map((row) => row.template_id));
        return [...previous, ...page.templates.filter((row) => !seen.has(row.template_id))];
      });
      setCursor(page.nextCursor);
      setLoadState("ready");
    } catch {
      if (current === generation.current) setLoadState("more_error");
    }
  }

  const hasPendingResult = sessionRef.current?.hasPendingResult ?? false;
  const pageFailure = loadState === "error" && templates.length > 0;
  return <section className={`brand-contract-templates ${styles.theme}`} aria-labelledby="brand-contract-templates-title">
    <div className="brand-contract-templates__heading">
      <div>
        <h2 id="brand-contract-templates-title">Reusable terms</h2>
        <p>Reusable payment schedules and notes.</p>
      </div>
      <button type="button" onClick={() => openEditor(null)}>New template</button>
    </div>
    <p className="brand-contract-templates__privacy" role="note">
      Templates add schedules and notes; campaign terms stay tied to accepted work.
    </p>
    {pageFailure && <div className="brand-contract-templates__state" role="alert">
      <p>Templates could not refresh.</p>
      <button type="button" onClick={() => {
        setLoadState("loading");
        setRetry((value) => value + 1);
      }}>Try again</button>
    </div>}
    {loadState === "loading" && templates.length === 0 &&
      <p className="brand-contract-templates__state" role="status">Loading saved terms…</p>}
    {loadState === "error" && templates.length === 0 &&
      <div className="brand-contract-templates__state" role="alert">
        <p>Saved terms could not load.</p>
        <button type="button" onClick={() => {
          setLoadState("loading");
          setRetry((value) => value + 1);
        }}>Try again</button>
      </div>}
    {loadState !== "loading" && loadState !== "error" && templates.length === 0 &&
      <div className="brand-contract-templates__empty" role="status">
        <span className="brand-contract-templates__empty-mark" aria-hidden="true">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor"
            strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
            <path d="M6 2h9l4 4v16H6zM15 2v5h4M9 12h7M9 16h7" />
          </svg>
        </span>
        <strong>No reusable terms yet</strong>
      </div>}
    {templates.length > 0 && <ul className="brand-contract-templates__list">
      {templates.map((template) => <li className="brand-contract-templates__card" key={template.template_id}>
        <div className={`brand-contracts__category brand-contracts__category--${template.campaign_kind}`}>
          <span>{kindLabels[template.campaign_kind]}</span>
          <span>Version {template.version}</span>
        </div>
        <div className="brand-contract-templates__body">
          <h3>{template.name}</h3>
          <p>Payment schedule: {scheduleLabel(template.payment_schedule)}</p>
          {template.additional_terms && <p className="brand-contract-templates__terms">{template.additional_terms}</p>}
          <div className="brand-contract-templates__actions">
            <button type="button" onClick={() => onUse(template)}>Use in draft</button>
            <button type="button" onClick={() => openEditor(template)}>Edit</button>
          </div>
        </div>
      </li>)}
    </ul>}
    {cursor && <button type="button" className="brand-contract-templates__more"
      disabled={loadState === "more"} onClick={() => void loadMore()}>
      {loadState === "more" ? "Loading…" : loadState === "more_error"
        ? "Retry loading more" : "Load more"}
    </button>}
    <dialog ref={dialogRef} className="brand-contract-templates__dialog"
      aria-labelledby={`brand-contract-template-${kindId}-title`}
      onClose={() => {
        if (!sessionRef.current?.hasPendingResult) setEditor(null);
      }}
      onCancel={(event) => {
        event.preventDefault();
        if (!sessionRef.current?.hasPendingResult && !saveBusy) setEditor(null);
      }}>
      {editor && <>
        <button className="brand-contract-templates__close" type="button"
          aria-label="Close reusable terms editor" disabled={hasPendingResult || saveBusy}
          onClick={closeEditor}>×</button>
        <p className="brand-contracts__eyebrow">Brand workspace</p>
        <h2 id={`brand-contract-template-${kindId}-title`}>
          {editor.template ? "Edit reusable terms" : "New reusable terms"}
        </h2>
        <p className="brand-contract-templates__privacy">
          This saves only a Brand term preference. It does not create, send, or sign a contract.
        </p>
        <form onSubmit={(event) => void submit(event)} className="brand-contract-templates__form">
          <label htmlFor="brand-template-name">Template name</label>
          <input id="brand-template-name" required maxLength={80} value={editor.name}
            disabled={hasPendingResult || saveBusy}
            onChange={(event) => setEditor({ ...editor, name: event.target.value })} />
          <label htmlFor="brand-template-category">Campaign category</label>
          <select id="brand-template-category" value={editor.campaignKind}
            disabled={hasPendingResult || saveBusy}
            onChange={(event) => setEditor({ ...editor,
              campaignKind: event.target.value as BrandContractTemplate["campaign_kind"] })}>
            {Object.entries(kindLabels).map(([value, label]) =>
              <option key={value} value={value}>{label}</option>)}
          </select>
          <label htmlFor="brand-template-schedule">Payment schedule</label>
          <select id="brand-template-schedule" required value={editor.paymentSchedule}
            disabled={hasPendingResult || saveBusy}
            onChange={(event) => setEditor({ ...editor,
              paymentSchedule: event.target.value as ContractPaymentSchedule | "" })}>
            <option value="">Choose a schedule</option>
            {scheduleOptions.map((option) =>
              <option key={option.value} value={option.value}>{option.label}</option>)}
          </select>
          <label htmlFor="brand-template-extra-terms">Extra notes</label>
          <textarea id="brand-template-extra-terms" maxLength={5000} rows={5}
            value={editor.additionalTerms} disabled={hasPendingResult || saveBusy}
            onChange={(event) => setEditor({ ...editor, additionalTerms: event.target.value })} />
          <p>These notes are copied into a private draft for review. They are not legal terms approved by Cosign.</p>
          {saveFailure && <p className="brand-contract-templates__error" role="alert">{saveFailure}</p>}
          <button className="brand-contract-templates__save" type="submit"
            disabled={!editor.paymentSchedule || saveBusy}>
            {saveBusy ? "Saving…" : hasPendingResult ? "Retry same save" : "Save template"}
          </button>
        </form>
      </>}
    </dialog>
  </section>;
}
