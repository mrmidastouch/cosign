"use client";

import { useMemo, useState, type FormEvent, type ReactNode } from "react";
import { CampaignPublishSession } from "@/lib/campaign-publish-session";
import { CampaignDraftSaveSession } from "@/lib/campaign-draft-save";
import { formFromSnapshot, saveInputFromForm, type CampaignDraftForm } from "@/lib/campaign-draft-form";
import { saveCampaignDraft, type CampaignSnapshot, type CampaignType } from "@/lib/supabase/campaigns";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  loadOwnCampaignPublication, publishPublicCampaign,
} from "@/lib/supabase/publish-public-campaign";
import { ShopProductGallery } from "./shop-product-gallery";
import { BrandCampaignIntakeControl } from "./brand-campaign-intake-control";
import type { SocialPlatform } from "@/lib/supabase/applications";

const kinds: { kind: CampaignType; label: string }[] = [
  { kind: "tiktok_shop", label: "TikTok Shop" },
  { kind: "ugc", label: "UGC" },
  { kind: "meta_ads", label: "Meta Ads" },
];

const platformLabels: Record<SocialPlatform, string> = {
  tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
  facebook: "Facebook", youtube: "YouTube",
};

function multiAccountPlatformOptions(form: CampaignDraftForm): SocialPlatform[] {
  if (form.kind === "tiktok_shop") return ["tiktok_shop"];
  if (form.kind === "meta_ads") return ["instagram", "facebook"];
  const required = form.requiredPlatform.trim().toLowerCase()
    .replace(/^tiktok shop$/, "tiktok_shop") as SocialPlatform;
  const all: SocialPlatform[] = ["tiktok", "tiktok_shop", "instagram", "facebook", "youtube"];
  return all.includes(required) ? [required] : all;
}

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

function publicationErrorMessage(cause: unknown): string {
  if (typeof cause === "object" && cause !== null && "code" in cause) {
    switch (cause.code) {
      case "22023": return "Complete the saved brief, deliverables, compensation, and category details. Shop campaigns also need 3–10 distinct product photos.";
      case "42501": return "This Brand is not verified for publication, or your owner access changed.";
      case "23505": return "A public listing of this type may already be active for this Brand.";
      case "55000": return "This draft can no longer use the first-publication action.";
      case "P0001": return "The campaign changed elsewhere. Copy any unsaved edits before reloading its latest version.";
    }
  }
  return cause instanceof Error ? cause.message : "Publication could not be confirmed.";
}

function Field({ label, children, hint }: { label: string; children: ReactNode; hint?: string }) {
  return <label className="campaign-editor__field">
    <span>{label}</span>
    {children}
    {hint && <small>{hint}</small>}
  </label>;
}

export function BrandCampaignEditor({ snapshot, workspaceId, brandName, appearance = "system" }: {
  snapshot: CampaignSnapshot;
  workspaceId: string;
  brandName: string;
  appearance?: "light" | "dark" | "system";
}) {
  const initial = useMemo(() => formFromSnapshot(snapshot), [snapshot]);
  const [form, setForm] = useState<CampaignDraftForm>(initial);
  const [lastSaved, setLastSaved] = useState<CampaignDraftForm>(initial);
  const [version, setVersion] = useState(snapshot.version.version);
  const [busy, setBusy] = useState(false);
  const [uncertain, setUncertain] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [published, setPublished] = useState(snapshot.campaign.state === "published");
  const [confirmPublish, setConfirmPublish] = useState(false);
  const [publishing, setPublishing] = useState(false);
  const [publishUncertain, setPublishUncertain] = useState(false);
  const [publishError, setPublishError] = useState<string | null>(null);
  const [publishMessage, setPublishMessage] = useState<string | null>(null);
  const saveSession = useMemo(() => {
    const client = createBrowserSupabaseClient();
    return new CampaignDraftSaveSession<CampaignDraftForm>(snapshot.version.version,
      (attempt) => saveCampaignDraft(client, saveInputFromForm(
        snapshot.campaign.id, attempt.expectedVersion, attempt.requestId, attempt.input,
      )));
  }, [snapshot.campaign.id, snapshot.version.version]);
  const publishSession = useMemo(() => {
    const client = createBrowserSupabaseClient();
    return new CampaignPublishSession(
      (attempt) => publishPublicCampaign(client, {
        campaignId: snapshot.campaign.id,
        expectedVersion: attempt.expectedVersion,
        requestId: attempt.requestId,
      }),
      () => loadOwnCampaignPublication(client, snapshot.campaign.id),
    );
  }, [snapshot.campaign.id]);
  const dirty = JSON.stringify(form) !== JSON.stringify(lastSaved);
  const firstPublicDraft = snapshot.campaign.state === "draft" &&
    snapshot.campaign.visibility === "public";
  const canPublish = firstPublicDraft && !published && !dirty && version > 1 &&
    !busy && !uncertain && !publishing && !publishUncertain;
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

  function setDeliverable(index: number, key: "title" | "instructions", value: string) {
    setForm((current) => ({ ...current, deliverableItems: current.deliverableItems.map(
      (item, position) => position === index ? { ...item, [key]: value } : item,
    ) }));
    setMessage(null);
  }

  function moveDeliverable(index: number, offset: -1 | 1) {
    setForm((current) => {
      const next = [...current.deliverableItems];
      const destination = index + offset;
      if (destination < 0 || destination >= next.length) return current;
      [next[index], next[destination]] = [next[destination], next[index]];
      return { ...current, deliverableItems: next };
    });
    setMessage(null);
  }

  function removeDeliverable(index: number) {
    setForm((current) => ({ ...current,
      deliverableItems: current.deliverableItems.filter((_, position) => position !== index),
    }));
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

  async function sendPublication(retry: boolean) {
    if (publishing || (!retry && !canPublish)) return;
    setPublishing(true);
    setPublishError(null);
    setPublishMessage(null);
    try {
      const confirmedVersion = retry
        ? await publishSession.retryPending()
        : await publishSession.publish(version);
      setPublished(true);
      setPublishUncertain(false);
      setConfirmPublish(false);
      setPublishMessage(`Version ${confirmedVersion} is published. Applications are open.`);
    } catch (cause) {
      const pending = publishSession.hasPendingResult;
      setPublishUncertain(pending);
      setPublishError(pending
        ? "The publication result is uncertain. Check the original request before publishing again."
        : publicationErrorMessage(cause));
    } finally { setPublishing(false); }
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

  return <div className={`campaign-editor campaign-editor--${appearance}`}>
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
            <ShopProductGallery campaignId={snapshot.campaign.id}
              paths={form.productImagePaths}
              onChange={(paths) => set("productImagePaths", paths)} />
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
          {area("deliverablesSummary", "Deliverables overview")}
          <section className="campaign-editor__deliverables" aria-labelledby="deliverables-heading">
            <h3 id="deliverables-heading">Deliverable checklist</h3>
            <p>List the individual items creators should submit. Timing and compensation stay at campaign level.</p>
            {form.deliverableItems.map((item, index) => <div
              className="campaign-editor__example" key={item.id}>
              <h4>Item {index + 1}</h4>
              <Field label="Title">
                <input maxLength={120} value={item.title}
                  onChange={(event) => setDeliverable(index, "title", event.target.value)} />
              </Field>
              <Field label="Instructions" hint="Optional · up to 2,000 characters">
                <textarea maxLength={2000} rows={3} value={item.instructions}
                  onChange={(event) => setDeliverable(index, "instructions", event.target.value)} />
              </Field>
              <div className="campaign-editor__deliverable-actions">
                <button type="button" disabled={index === 0}
                  onClick={() => moveDeliverable(index, -1)}>Move up</button>
                <button type="button" disabled={index === form.deliverableItems.length - 1}
                  onClick={() => moveDeliverable(index, 1)}>Move down</button>
                <button type="button" onClick={() => removeDeliverable(index)}>Remove item</button>
              </div>
            </div>)}
            <button type="button" className="campaign-editor__retry"
              disabled={form.deliverableItems.length >= 50}
              onClick={() => set("deliverableItems", [...form.deliverableItems, {
                id: crypto.randomUUID(), title: "", instructions: "",
              }])}>
              {form.deliverableItems.length >= 50 ? "Checklist limit reached" : "Add checklist item"}
            </button>
          </section>
          {text("accountRequirements", "Required account or platform")}
          <section className="campaign-editor__account-rule" aria-labelledby="account-rule-heading">
            <h3 id="account-rule-heading">Require two accounts from a platform</h3>
            <p>Choose a platform only when this brief requires two distinct, verified accounts. Creators must select both to apply.</p>
            <div role="group" aria-label="Platforms requiring two accounts">
              {multiAccountPlatformOptions(form).map((platform) => <label key={platform}>
                <input type="checkbox"
                  checked={form.requiredTwoAccountPlatforms.includes(platform)}
                  onChange={(event) => set("requiredTwoAccountPlatforms", event.target.checked
                    ? [...form.requiredTwoAccountPlatforms, platform]
                    : form.requiredTwoAccountPlatforms.filter((item) => item !== platform))} />
                <span>{platformLabels[platform]}</span>
              </label>)}
            </div>
          </section>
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
          disabled={busy || uncertain || publishing || publishUncertain || !dirty}>
          {busy ? "Saving…" : "Save campaign changes"}
        </button>
        {firstPublicDraft && !published && <section className="campaign-editor__publish">
          <h2>Publish listing</h2>
          <p>Publish the saved version to the Creator Board and open applications. Shop listings need 3–10 verified product photos.</p>
          {publishError && <p className="campaign-editor__notice is-error" role="alert">{publishError}</p>}
          {publishUncertain ? <button type="button" className="campaign-editor__retry"
            disabled={publishing} onClick={() => void sendPublication(true)}>
            {publishing ? "Checking publication…" : "Check original publication"}
          </button> : confirmPublish ? <div className="campaign-editor__publish-confirm">
            <p>Make saved version {version} public and open applications?</p>
            <button type="button" disabled={!canPublish}
              onClick={() => void sendPublication(false)}>
              {publishing ? "Publishing…" : "Publish public listing"}
            </button>
            <button type="button" onClick={() => setConfirmPublish(false)}>Cancel</button>
          </div> : <button type="button" className="campaign-editor__publish-open"
            disabled={!canPublish} onClick={() => setConfirmPublish(true)}>
            Review publication
          </button>}
          {!canPublish && !publishUncertain &&
            <small>Save a complete draft before publication is available.</small>}
        </section>}
        {publishMessage && <p className="campaign-editor__notice" role="status">
          {publishMessage}{dirty ? " Newer edits remain an unpublished draft." : ""}
        </p>}
      </form>
      {published && <BrandCampaignIntakeControl campaignId={snapshot.campaign.id} />}
    </main>
  </div>;
}
