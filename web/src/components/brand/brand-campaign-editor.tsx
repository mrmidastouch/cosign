"use client";

import { useMemo, useState, type FormEvent, type ReactNode } from "react";
import { CampaignDraftSaveSession } from "@/lib/campaign-draft-save";
import { formFromSnapshot, saveInputFromForm, type CampaignDraftForm } from "@/lib/campaign-draft-form";
import { saveCampaignDraft, type CampaignSnapshot, type CampaignType } from "@/lib/supabase/campaigns";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";

const kinds: { kind: CampaignType; label: string }[] = [
  { kind: "tiktok_shop", label: "TikTok Shop" },
  { kind: "ugc", label: "UGC" },
  { kind: "meta_ads", label: "Meta Ads" },
];

function errorMessage(cause: unknown): string {
  if (typeof cause === "object" && cause !== null && "code" in cause) {
    switch (cause.code) {
      case "P0001": return "This campaign changed elsewhere. Your edits are still here. Copy them before reloading the latest version.";
      case "42501": return "You no longer have permission to save this campaign.";
      case "55000": return "This campaign can no longer be edited.";
      case "22023": case "23514": return "A field was rejected. Check links, amounts, and campaign details, then save again.";
    }
  }
  return cause instanceof Error ? cause.message : "The save could not be confirmed.";
}

function Field({ label, children, hint }: { label: string; children: ReactNode; hint?: string }) {
  return <label className="campaign-editor__field">
    <span>{label}</span>
    {children}
    {hint && <small>{hint}</small>}
  </label>;
}

export function BrandCampaignEditor({ snapshot, workspaceId, brandName }: {
  snapshot: CampaignSnapshot;
  workspaceId: string;
  brandName: string;
}) {
  const initial = useMemo(() => formFromSnapshot(snapshot), [snapshot]);
  const [form, setForm] = useState<CampaignDraftForm>(initial);
  const [lastSaved, setLastSaved] = useState<CampaignDraftForm>(initial);
  const [version, setVersion] = useState(snapshot.version.version);
  const [busy, setBusy] = useState(false);
  const [uncertain, setUncertain] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const saveSession = useMemo(() => {
    const client = createBrowserSupabaseClient();
    return new CampaignDraftSaveSession<CampaignDraftForm>(snapshot.version.version,
      (attempt) => saveCampaignDraft(client, saveInputFromForm(
        snapshot.campaign.id, attempt.expectedVersion, attempt.requestId, attempt.input,
      )));
  }, [snapshot.campaign.id, snapshot.version.version]);
  const dirty = JSON.stringify(form) !== JSON.stringify(lastSaved);
  const backHref = `/brand/campaigns?workspace=${encodeURIComponent(workspaceId)}`;

  function set<K extends keyof CampaignDraftForm>(key: K, value: CampaignDraftForm[K]) {
    setForm((current) => ({ ...current, [key]: value }));
    setMessage(null);
  }

  function setExample(index: number, key: "url" | "note", value: string) {
    setForm((current) => ({ ...current, examples: current.examples.map((example, position) =>
      position === index ? { ...example, [key]: value } : example,
    ) }));
    setMessage(null);
  }

  async function send(retry: boolean) {
    if (busy) return;
    setBusy(true);
    setError(null);
    setMessage(null);
    try {
      // Validate locally before the session pins a request ID. A rejected form
      // can then be corrected without entering the unknown-result retry path.
      if (!retry) saveInputFromForm(snapshot.campaign.id,
        saveSession.confirmedVersion, crypto.randomUUID(), form);
      const result = retry ? await saveSession.retryPending() : await saveSession.save(form);
      setLastSaved(result.savedInput);
      setVersion(result.version);
      setUncertain(false);
      setMessage(`Draft saved as version ${result.version}.`);
    } catch (cause) {
      const pending = saveSession.hasPendingResult;
      setUncertain(pending);
      setError(pending
        ? "The server response is uncertain. Retry the original save to confirm it before saving newer edits."
        : errorMessage(cause));
    } finally { setBusy(false); }
  }

  function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    void send(false);
  }

  const text = (key: keyof CampaignDraftForm, label: string, hint?: string) =>
    <Field label={label} hint={hint}>
      <input value={form[key] as string} onChange={(event) => set(key, event.target.value)} />
    </Field>;
  const area = (key: keyof CampaignDraftForm, label: string, hint?: string) =>
    <Field label={label} hint={hint}>
      <textarea rows={4} value={form[key] as string}
        onChange={(event) => set(key, event.target.value)} />
    </Field>;

  return <div className="campaign-editor">
    <header className="campaign-editor__top">
      <img src="/cosign-wordmark.png" alt="Cosign" />
      <span>{brandName}</span>
    </header>
    <main className="campaign-editor__sheet">
      <a className="campaign-editor__close" href={backHref} aria-label="Close campaign editor">×</a>
      <p className="campaign-editor__eyebrow">Campaign draft · version {version}</p>
      <h1>Edit campaign</h1>
      <p className="campaign-editor__lede">Changes are saved as a new draft version. Your public listing stays on its published version.</p>
      <div className="campaign-editor__types" aria-label="Campaign type">
        {kinds.map(({ kind, label }) => <span key={kind}
          className={kind === snapshot.kind ? "is-current" : ""}
          aria-current={kind === snapshot.kind ? "true" : undefined}>{label}</span>)}
      </div>
      <form onSubmit={onSubmit}>
        <section className="campaign-editor__section">
          <h2>Campaign details</h2>
          {text("title", "Campaign name")}
          {snapshot.kind === "tiktok_shop" && <>
            {text("productName", "Product name")}
            <Field label="Shop product URL">
              <input type="url" value={form.shopProductUrl}
                onChange={(event) => set("shopProductUrl", event.target.value)} />
            </Field>
            <Field label="Product video URL" hint="Optional">
              <input type="url" value={form.productVideoUrl}
                onChange={(event) => set("productVideoUrl", event.target.value)} />
            </Field>
            <div className="campaign-editor__media" aria-label="Product photos">
              <h3>Product photos</h3>
              <p>Shop listings need 3–10 product photos before publication.</p>
              <div className="campaign-editor__gallery">
                {Array.from({ length: Math.max(3, form.productImagePaths.length) }, (_, index) =>
                  <div className="campaign-editor__photo" key={index}>
                    <span>{form.productImagePaths[index] ? `Photo ${index + 1}` : "+"}</span>
                  </div>)}
              </div>
              <small>Photo upload is being connected. Existing photo references are preserved when you save.</small>
            </div>
          </>}
          {snapshot.kind === "ugc" && <>
            {text("postingModel", "Posting model", "For example, creator posts or delivers content only")}
            {text("requiredPlatform", "Required platform")}
            <Field label="Revision rounds">
              <input type="number" min="0" step="1" value={form.revisionRounds}
                onChange={(event) => set("revisionRounds", event.target.value)} />
            </Field>
            {area("usageTerms", "Usage terms")}
          </>}
          {snapshot.kind === "meta_ads" && <>
            {area("creativeScope", "Creative scope")}
            <div className="campaign-editor__pair">
              <Field label="Planned Meta ad budget">
                <input type="text" inputMode="decimal" value={form.plannedAdBudget}
                  onChange={(event) => set("plannedAdBudget", event.target.value)} />
              </Field>
              {text("adBudgetCurrencyCode", "Ad budget currency")}
            </div>
            {area("usageTerms", "Ad usage and permission terms")}
          </>}
          <div className="campaign-editor__pair">
            <Field label="Flat payout">
              <input type="text" inputMode="decimal" value={form.flatPay}
                onChange={(event) => set("flatPay", event.target.value)} />
            </Field>
            {text("currencyCode", "Payout currency")}
          </div>
          {area("commissionTerms", "Commission terms")}
          {area("productTerms", "Product terms")}
          {area("reimbursementTerms", "Reimbursement terms")}
          {area("deliverablesSummary", "Deliverables")}
          {text("accountRequirements", "Required account or platform")}
          <Field label="Campaign due date">
            <input type="datetime-local" value={form.dueAt}
              onChange={(event) => set("dueAt", event.target.value)} />
          </Field>
          {area("rightsSummary", "Rights summary")}
          {area("requirements", "Other requirements")}
          {area("brief", "Campaign brief")}
        </section>
        <section className="campaign-editor__section">
          <h2>Video examples</h2>
          <p>Share up to three links and what creators should notice.</p>
          {form.examples.map((example, index) => <div className="campaign-editor__example" key={index}>
            <h3>Example {index + 1}</h3>
            <Field label="What should the creator notice?">
              <input value={example.note}
                onChange={(event) => setExample(index, "note", event.target.value)} />
            </Field>
            <Field label="Video or reference link">
              <input type="url" value={example.url}
                onChange={(event) => setExample(index, "url", event.target.value)} />
            </Field>
          </div>)}
        </section>
        {error && <p className="campaign-editor__notice is-error" role="alert">{error}</p>}
        {message && <p className="campaign-editor__notice" role="status">
          {message}{dirty ? " Newer edits are still unsaved." : ""}
        </p>}
        {uncertain && <button type="button" className="campaign-editor__retry"
          disabled={busy} onClick={() => void send(true)}>
          {busy ? "Checking save…" : "Retry original save"}
        </button>}
        <button className="campaign-editor__save" type="submit"
          disabled={busy || uncertain || !dirty}>
          {busy ? "Saving…" : "Save campaign changes"}
        </button>
      </form>
    </main>
  </div>;
}
