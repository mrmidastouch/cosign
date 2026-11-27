"use client";

import Link from "next/link";
import { useEffect, useLayoutEffect, useMemo, useRef, useState, type FormEvent, type ReactNode } from "react";
import { saveAssignedCampaignDraft } from "@/app/brand/campaigns/[id]/edit/actions";
import { delegatedEditorSnapshot, type BrandCampaignEditorMode } from "@/lib/brand-campaign-editor-access";
import {
  brandCampaignPublicationState, recoveredCampaignPublicationMessage,
} from "@/lib/brand-campaign-publication-state";
import { CampaignPublishSession } from "@/lib/campaign-publish-session";
import {
  brandCampaignPublishAttemptKey, clearPendingBrandCampaignPublish,
  readPendingBrandCampaignPublish, savePendingBrandCampaignPublish,
} from "@/lib/brand-campaign-publish-attempt.mjs";
import { invalidMultiAccountPlatforms, multiAccountPlatformOptions } from "@/lib/campaign-account-requirements";
import { CampaignDraftSaveSession, type CampaignSaveResult } from "@/lib/campaign-draft-save";
import {
  formFromSnapshot, metaAdsBudgetAmountIssue, metaAdsBudgetCurrencyIssue,
  ugcCreatorRequirementIssue,
  saveInputFromForm, type CampaignDraftForm,
} from "@/lib/campaign-draft-form";
import {
  applyLaterCampaignDraftEdits, clearBrandCampaignEditorDraft, loadBrandCampaignEditorDraft,
  loadPendingBrandCampaignSave,
  rebaseBrandCampaignEditorDraft, sameCampaignDraftForm, saveBrandCampaignEditorDraft,
  storePendingBrandCampaignSave, type BrandCampaignEditorDraft, type BrandCampaignSave,
} from "@/lib/brand-campaign-editor-draft";
import { loadCampaignSnapshot, saveCampaignDraft, type CampaignSnapshot, type CampaignType } from "@/lib/supabase/campaigns";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { runWithOwnerAccess } from "@/lib/supabase/owner-access";
import {
  loadOwnCampaignPublication, publishInviteOnlyCampaign, publishPublicCampaign,
} from "@/lib/supabase/publish-public-campaign";
import { ShopProductGallery } from "./shop-product-gallery";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { useProductAnalytics } from "@/components/analytics/product-analytics-provider";
import { BrandCampaignIntakeControl } from "./brand-campaign-intake-control";
import type { SocialPlatform } from "@/lib/supabase/applications";
import styles from "./brand-campaign-editor.module.css";

const kinds: { kind: CampaignType; label: string }[] = [
  { kind: "tiktok_shop", label: "TikTok Shop" },
  { kind: "ugc", label: "UGC" },
  { kind: "meta_ads", label: "Meta Ads" },
];

const platformLabels: Record<SocialPlatform, string> = {
  tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
  facebook: "Facebook", youtube: "YouTube",
};

function errorMessage(cause: unknown): string {
  if (typeof cause === "object" && cause !== null && "code" in cause) {
    switch (cause.code) {
      case "P0001": case "40001": return "This campaign changed elsewhere. Review your edits against the latest version.";
      case "42501": return "You no longer have permission to save this campaign.";
      case "55000": return "This campaign can no longer be edited.";
      case "22023": case "23514": return "A field was rejected. Check links, amounts, and campaign details, then save again.";
    }
  }
  // Database and browser errors can contain internal details. Known, actionable
  // cases above stay specific; everything else gets a short recovery action.
  return "Couldn’t save these changes. They’re still on this page; try again.";
}

function isStaleCampaignVersion(cause: unknown): boolean {
  return typeof cause === "object" && cause !== null && "code" in cause
    && (cause.code === "P0001" || cause.code === "40001");
}

function publicationErrorMessage(cause: unknown): string {
  if (cause instanceof Error && cause.message.startsWith("The publication retry could not be saved")) {
    return "Couldn’t publish this version. The saved draft is unchanged. Enable browser storage and try again.";
  }
  if (typeof cause === "object" && cause !== null && "code" in cause) {
    const message = "message" in cause && typeof cause.message === "string" ? cause.message : "";
    switch (message) {
      case "campaign_brief_incomplete":
        return "The saved brief needs a name, description, deliverables, and compensation. Any due date or application close date must be in the future.";
      case "shop_campaign_details_incomplete":
        return "Add a product name and valid TikTok Shop product URL, then save the draft.";
      case "shop_campaign_images_incomplete":
        return "Use 3–10 distinct uploaded JPEG, PNG, or WebP product photos. The server checks file ownership and type.";
      case "ugc_campaign_details_incomplete":
        return "Add the UGC posting model and usage terms, then save the draft.";
      case "ugc_creator_requirements_incomplete":
        return "Add the Creator account type and, for an existing account, choose an age minimum or no minimum.";
      case "meta_campaign_details_incomplete":
        return "Add the Meta Ads creative scope and usage terms, then save the draft.";
      case "meta_campaign_goal_missing":
        return "Add a campaign goal in the overview, save the draft, and publish again.";
    }
    switch (cause.code) {
      case "22023": return "A required campaign field was rejected. Check the saved brief and campaign type details.";
      case "42501": return "Verify the Brand workspace and confirm you still have owner access before publishing.";
      case "23505": return "A public listing of this type may already be active for this Brand.";
      case "55000": return "This saved version can no longer be published.";
      case "P0001": return "The campaign changed elsewhere. Copy any unsaved edits before reloading its latest version.";
    }
  }
  return "Couldn’t publish this version. The saved draft is unchanged; try again.";
}

type PublicationCheck = { label: string; complete: boolean; target: string };

function campaignEditorStorage(): Storage | undefined {
  try { return window.sessionStorage; } catch { return undefined; }
}

function hasHttpShopUrl(value: string): boolean {
  const trimmed = value.trim();
  if (!/^https?:\/\/[^\s/]+(?:\/[^\s]*)?$/i.test(trimmed)) return false;
  try {
    const url = new URL(trimmed);
    return (url.protocol === "http:" || url.protocol === "https:") && Boolean(url.hostname);
  } catch {
    return false;
  }
}

function publicationChecks(form: CampaignDraftForm): PublicationCheck[] {
  const checks: PublicationCheck[] = [
    { label: "Campaign name", complete: Boolean(form.title.trim()), target: "campaign-title" },
    { label: "Campaign brief", complete: Boolean(form.brief.trim()), target: "campaign-brief" },
    { label: "Deliverables overview", complete: Boolean(form.deliverablesSummary.trim()), target: "campaign-deliverables-overview" },
    {
      label: "Checklist item titles",
      complete: form.deliverableItems.every((item) => item.title.trim().length >= 1 && item.title.trim().length <= 120),
      target: "campaign-deliverables",
    },
    {
      label: "Compensation terms",
      complete: (Number.isFinite(Number(form.flatPay.trim())) && Number(form.flatPay.trim()) > 0)
        || [form.commissionTerms, form.productTerms, form.reimbursementTerms]
          .some((term) => Boolean(term.trim())),
      target: "campaign-compensation",
    },
  ];

  if (form.dueAt) {
    const dueAt = new Date(form.dueAt).getTime();
    checks.push({ label: "A future campaign due date", complete: Number.isFinite(dueAt) && dueAt > Date.now(), target: "campaign-due-date" });
  }

  switch (form.kind) {
    case "tiktok_shop": {
      const uniqueImages = new Set(form.productImagePaths.filter(Boolean));
      checks.push(
        { label: "Product name", complete: Boolean(form.productName.trim()), target: "campaign-product-name" },
        { label: "Valid TikTok Shop product URL", complete: hasHttpShopUrl(form.shopProductUrl), target: "campaign-shop-url" },
        { label: "3–10 uploaded product photos", complete: uniqueImages.size >= 3 && uniqueImages.size <= 10, target: "campaign-product-photos" },
      );
      break;
    }
    case "ugc":
      checks.push(
        { label: "Posting model", complete: Boolean(form.postingModel.trim()), target: "campaign-posting-model" },
        { label: "Usage terms", complete: Boolean(form.usageTerms.trim()), target: "campaign-usage-terms" },
        { label: "Creator account requirements", complete: ugcCreatorRequirementIssue(form, true) === null,
          target: "campaign-creator-account-setup" },
      );
      break;
    case "meta_ads":
      checks.push(
        { label: "Campaign goal", complete: Boolean(form.requirements.trim()),
          target: "campaign-campaign-goal" },
        { label: "Creative scope", complete: Boolean(form.creativeScope.trim()), target: "campaign-creative-scope" },
        { label: "Supported Meta ad budget currency", complete: metaAdsBudgetCurrencyIssue(form.adBudgetCurrencyCode) === null,
          target: "campaign-ad-budget-currency" },
        { label: "Valid planned Meta ad budget", complete: metaAdsBudgetAmountIssue(
          form.plannedAdBudget, form.adBudgetCurrencyCode,
        ) === null, target: "campaign-planned-ad-budget" },
        { label: "Ad usage and permission terms", complete: Boolean(form.usageTerms.trim()), target: "campaign-usage-terms" },
      );
      break;
  }

  return checks;
}

function Field({ label, children, hint }: { label: string; children: ReactNode; hint?: string }) {
  return <label className="campaign-editor__field">
    <span>{label}</span>
    {children}
    {hint && <small>{hint}</small>}
  </label>;
}

type BrandCampaignEditorProps = {
  snapshot: CampaignSnapshot;
  editMode: BrandCampaignEditorMode;
  workspaceId: string;
  userId: string;
  brandName: string;
  ready: Record<string, boolean>;
  appearance?: "light" | "dark" | "system";
  inviteOnlyReady?: boolean;
};

export function BrandCampaignEditor(props: BrandCampaignEditorProps) {
  const { snapshot, workspaceId, userId, editMode } = props;
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  // The App Router can reuse a client page instance when only a dynamic
  // campaign ID or workspace query changes. Key the stateful editor by its
  // authorization/data scope so form, publication state, and retry sessions
  // can never bleed into the next campaign or signed-in owner.
  const scopeKey = `${userId}:${workspaceId}:${snapshot.campaign.id}:${editMode}`;
  return <BrandCampaignEditorSession key={`${scopeKey}:${snapshot.version.version}`} {...props} client={client} />;
}

function BrandCampaignEditorSession({ snapshot, workspaceId, userId, brandName, appearance = "system",
  ready, editMode, inviteOnlyReady = false, client }: BrandCampaignEditorProps & {
  client: ReturnType<typeof createBrowserSupabaseClient>;
}) {
  const workspaceOwner = editMode === "owner";
  const inviteOnly = snapshot.campaign.visibility === "invite_only";
  const productAnalytics = useProductAnalytics();
  const initial = useMemo(() => formFromSnapshot(snapshot), [snapshot]);
  const [form, setForm] = useState<CampaignDraftForm>(initial);
  const currentForm = useRef(form);
  useLayoutEffect(() => { currentForm.current = form; }, [form]);
  const [lastSaved, setLastSaved] = useState<CampaignDraftForm>(initial);
  const [draftRecovery, setDraftRecovery] = useState<"checking" | "ready">("checking");
  const [recoveredDraft, setRecoveredDraft] = useState(false);
  const [versionRecovery, setVersionRecovery] = useState<BrandCampaignEditorDraft | null>(null);
  const [recoveryChoices, setRecoveryChoices] = useState<Record<string, "mine" | "saved">>({});
  const [version, setVersion] = useState(snapshot.version.version);
  const [campaignState, setCampaignState] = useState(snapshot.campaign.state);
  const [publishedVersion, setPublishedVersion] = useState(snapshot.campaign.published_version);
  const [busy, setBusy] = useState(false);
  const [uncertain, setUncertain] = useState(false);
  const [staleVersion, setStaleVersion] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [published, setPublished] = useState(snapshot.campaign.state === "published");
  const [confirmPublish, setConfirmPublish] = useState(false);
  const [publishing, setPublishing] = useState(false);
  const [publishUncertain, setPublishUncertain] = useState(false);
  const [publishAttemptScope, setPublishAttemptScope] = useState<string | null>(null);
  const [publishError, setPublishError] = useState<string | null>(null);
  const [publishMessage, setPublishMessage] = useState<string | null>(null);
  const [publicationRevision, setPublicationRevision] = useState(0);
  const draftScope = useMemo(() => ({
    userId, workspaceId, campaignId: snapshot.campaign.id, mode: editMode,
  }), [userId, workspaceId, snapshot.campaign.id, editMode]);
  const publishAttemptKey = useMemo(() => brandCampaignPublishAttemptKey(draftScope), [draftScope]);
  const saveSession = useMemo(() => {
    return new CampaignDraftSaveSession<BrandCampaignSave>(snapshot.version.version,
      async (attempt) => {
        const input = attempt.input.payload;
        if (workspaceOwner) return runWithOwnerAccess(client, userId, (owner) => saveCampaignDraft(owner, input));
        const result = await saveAssignedCampaignDraft(userId, workspaceId, input);
        if ("code" in result) throw result;
        return result.version;
      }, undefined, (attempt, pending) => {
        try {
          storePendingBrandCampaignSave(window.sessionStorage, draftScope, attempt, pending);
        } catch {
          // The attempt remains available in memory when browser storage is unavailable.
        }
      });
  }, [client, draftScope, snapshot.version.version, userId, workspaceId, workspaceOwner]);
  const publishSession = useMemo(() => {
    return new CampaignPublishSession(
      (attempt) => runWithOwnerAccess(client, userId, (owner) =>
        (inviteOnly ? publishInviteOnlyCampaign : publishPublicCampaign)(owner, {
          campaignId: snapshot.campaign.id,
          expectedVersion: attempt.expectedVersion,
          requestId: attempt.requestId,
        })),
      () => runWithOwnerAccess(client, userId, (owner) =>
        loadOwnCampaignPublication(owner, snapshot.campaign.id, workspaceId)),
      undefined,
      (attempt, clearedRequestId) => {
        if (attempt) savePendingBrandCampaignPublish(campaignEditorStorage(), draftScope, attempt);
        else clearPendingBrandCampaignPublish(campaignEditorStorage(), draftScope, clearedRequestId);
      },
    );
  }, [client, draftScope, inviteOnly, snapshot.campaign.id, userId, workspaceId]);
  const publishAttemptReady = publishAttemptScope === publishAttemptKey;
  useEffect(() => {
    if (!workspaceOwner) return;
    let active = true;
    setPublishAttemptScope(null);
    setPublishUncertain(false);
    setPublishError(null);
    setConfirmPublish(false);
    const attempt = readPendingBrandCampaignPublish(campaignEditorStorage(), draftScope);
    if (attempt) {
      if (publishSession.restorePending(attempt)) {
        setPublishUncertain(true);
        setPublishError("A previous publication needs confirmation. Retry the original request before publishing again.");
      } else {
        clearPendingBrandCampaignPublish(campaignEditorStorage(), draftScope, attempt.requestId);
      }
    }
    if (active) setPublishAttemptScope(publishAttemptKey);
    return () => { active = false; };
  }, [draftScope, publishAttemptKey, publishSession, workspaceOwner]);
  useEffect(() => {
    let recovered: BrandCampaignEditorDraft | null = null;
    const storage = campaignEditorStorage();
    let attempt = null;
    if (storage) {
      try { recovered = loadBrandCampaignEditorDraft(storage, draftScope, initial); } catch {
        // Storage can be disabled by browser policy. The editor stays usable.
      }
      try { attempt = loadPendingBrandCampaignSave(storage, draftScope, initial.kind); } catch {
        // Form recovery can still proceed if the attempt cannot be read.
      }
    }
    if (attempt) {
      saveSession.restorePending(attempt);
      setForm(recovered?.form ?? attempt.input.form);
      setLastSaved(recovered?.base ?? initial);
      setVersion(recovered?.version ?? attempt.expectedVersion);
      setUncertain(true);
      setError("A previous save needs confirmation. Retry the original save before saving newer edits.");
    } else if (recovered && !sameCampaignDraftForm(recovered.form, initial)) {
      if (recovered.version === snapshot.version.version) {
        setForm(recovered.form);
        setRecoveredDraft(true);
      } else {
        setVersionRecovery(recovered);
      }
    }
    setDraftRecovery("ready");
  }, [draftScope, initial, saveSession, snapshot.version.version]);
  useEffect(() => {
    if (draftRecovery !== "ready" || versionRecovery) return;
    try {
      if (sameCampaignDraftForm(form, lastSaved)) {
        clearBrandCampaignEditorDraft(window.sessionStorage, draftScope);
      } else {
        saveBrandCampaignEditorDraft(window.sessionStorage, draftScope, version, form, lastSaved);
      }
    } catch {
      // Local recovery is best-effort and never blocks an explicit server save.
    }
  }, [draftRecovery, draftScope, form, lastSaved, version, versionRecovery]);
  const draftBlocked = draftRecovery !== "ready" || versionRecovery !== null;
  const recoveryReview = useMemo(() => versionRecovery && versionRecovery.version < version
    ? rebaseBrandCampaignEditorDraft(versionRecovery, lastSaved, recoveryChoices) : null,
  [versionRecovery, version, lastSaved, recoveryChoices]);
  const dirty = !sameCampaignDraftForm(form, lastSaved);
  const incompletePublicationChecks = publicationChecks(form).filter(({ complete }) => !complete);
  const adBudgetCurrencyIssue = snapshot.kind === "meta_ads"
    ? metaAdsBudgetCurrencyIssue(form.adBudgetCurrencyCode) : null;
  const adBudgetAmountIssue = snapshot.kind === "meta_ads"
    ? metaAdsBudgetAmountIssue(form.plannedAdBudget, form.adBudgetCurrencyCode) : null;
  const incompatibleAccountPlatforms = invalidMultiAccountPlatforms(form);
  const hasSaveFeedback = Boolean(error || message);
  const campaignEditable = campaignState === "draft" || campaignState === "published" || campaignState === "paused";
  const publicationState = brandCampaignPublicationState({
    campaignState,
    visibility: snapshot.campaign.visibility,
    published,
    publishedVersion,
    latestVersion: version,
    inviteOnlyReady,
  });
  const { firstPublicDraft, pausedListing: pausedCampaign } = publicationState;
  const showPublication = workspaceOwner && publicationState.canShowPublication;
  const publicationActionAvailable = workspaceOwner && publicationState.canStartPublication;
  const kindLabel = kinds.find(({ kind }) => kind === snapshot.kind)?.label ?? "Campaign";
  const canPublish = publicationActionAvailable &&
    !dirty && !staleVersion && incompletePublicationChecks.length === 0 &&
    !busy && !uncertain && !publishing && !publishUncertain && publishAttemptReady && !draftBlocked;
  const backHref = `/brand/campaigns?workspace=${encodeURIComponent(workspaceId)}`;
  const publishedActionHref = inviteOnly
    ? `/brand/creators?workspace=${encodeURIComponent(workspaceId)}`
    : `/brand/campaigns/${encodeURIComponent(snapshot.campaign.id)}/applicants?workspace=${encodeURIComponent(workspaceId)}`;
  const publishedActionLabel = inviteOnly ? "Find Creators" : "View applicants";
  const isInitialDraft = workspaceOwner && (firstPublicDraft || (inviteOnly && publicationActionAvailable && !published)) && snapshot.version.version === 1 &&
    !snapshot.version.title?.trim();
  const versionLabel = !campaignEditable && publishedVersion !== null
    ? `Closed · version ${publishedVersion}`
    : pausedCampaign && publishedVersion !== null
    ? version > publishedVersion
      ? `Paused · draft ${version} · live ${publishedVersion}`
      : `Paused · live ${publishedVersion}`
    : publishedVersion !== null && published
      ? version > publishedVersion ? `Draft ${version} · live ${publishedVersion}` : `Live ${publishedVersion}`
      : `Draft ${version}`;
  const saveStatus = versionRecovery ? "Edits to review"
    : !campaignEditable ? "Editing closed"
    : staleVersion ? "Reload needed"
    : uncertain ? "Save needs confirmation"
      : dirty ? "Unsaved edits"
        : pausedCampaign && publishedVersion !== null
          ? version > publishedVersion ? `Paused · draft ${version}` : `Paused · live ${publishedVersion}`
          : publishedVersion !== null && published && version > publishedVersion
          ? `Draft ${version} · live ${publishedVersion}`
          : publishedVersion !== null && published && version === publishedVersion
            ? `Live version ${publishedVersion}` : `Version ${version} saved`;
  function clearEditFeedback() {
    if (!staleVersion && !uncertain) setError(null);
    setMessage(null);
    setPublishError(null);
    setPublishMessage(null);
    setConfirmPublish(false);
  }

  function set<K extends keyof CampaignDraftForm>(key: K, value: CampaignDraftForm[K]) {
    setForm((current) => ({ ...current, [key]: value }));
    clearEditFeedback();
  }

  function setExample(index: number, key: "url" | "note", value: string) {
    setForm((current) => ({ ...current, examples: current.examples.map((example, position) =>
      position === index ? { ...example, [key]: value } : example,
    ) }));
    clearEditFeedback();
  }

  function setDeliverable(index: number, key: "title" | "instructions", value: string) {
    setForm((current) => ({ ...current, deliverableItems: current.deliverableItems.map(
      (item, position) => position === index ? { ...item, [key]: value } : item,
    ) }));
    clearEditFeedback();
  }

  function moveDeliverable(index: number, offset: -1 | 1) {
    setForm((current) => {
      const next = [...current.deliverableItems];
      const destination = index + offset;
      if (destination < 0 || destination >= next.length) return current;
      [next[index], next[destination]] = [next[destination], next[index]];
      return { ...current, deliverableItems: next };
    });
    clearEditFeedback();
  }

  function removeDeliverable(index: number) {
    setForm((current) => ({ ...current,
      deliverableItems: current.deliverableItems.filter((_, position) => position !== index),
    }));
    clearEditFeedback();
  }

  async function loadCurrentSnapshot(minimumVersion: number): Promise<CampaignSnapshot> {
    const latest = await runWithOwnerAccess(client, userId, (owner) =>
      loadCampaignSnapshot(owner, snapshot.campaign.id, "latest"));
    if (!latest || latest.campaign.brand_workspace_id !== workspaceId || latest.kind !== initial.kind
        || latest.version.version < minimumVersion) {
      throw new Error("The latest campaign version could not be determined.");
    }
    return workspaceOwner ? latest : delegatedEditorSnapshot(latest);
  }

  function applyCurrentPublication(campaign: CampaignSnapshot["campaign"]) {
    setCampaignState(campaign.state);
    setPublished(campaign.state === "published");
    setPublishedVersion(campaign.published_version);
    setPublicationRevision((revision) => revision + 1);
  }

  function stageEditReview(review: BrandCampaignEditorDraft & { base: CampaignDraftForm }) {
    setVersionRecovery(review);
    try {
      saveBrandCampaignEditorDraft(window.sessionStorage, draftScope, review.version, review.form, review.base);
    } catch {
      // The review can still be completed in this editor.
    }
  }

  async function reconcileSavedDraft(receipt: CampaignSaveResult<BrandCampaignSave>): Promise<number> {
    const latest = await loadCurrentSnapshot(Math.max(receipt.version, saveSession.confirmedVersion));
    const latestForm = formFromSnapshot(latest);
    const latestVersion = latest.version.version;
    const laterEdits = currentForm.current;
    const savedForm = receipt.savedInput.form;
    setLastSaved(latestForm);
    if (latestVersion === receipt.version) {
      setForm(applyLaterCampaignDraftEdits(laterEdits, savedForm, latestForm));
    } else {
      setForm(latestForm);
      if (!sameCampaignDraftForm(laterEdits, savedForm)) {
        stageEditReview({ version: receipt.version, form: laterEdits, base: savedForm });
      }
    }
    applyCurrentPublication(latest.campaign);
    return latestVersion;
  }

  async function send(retry: boolean) {
    if (draftBlocked || busy || publishing ||
        (!retry && (!campaignEditable || uncertain || staleVersion || publishUncertain))) return;
    clearEditFeedback();
    let checkingLatest = false;
    let submit: () => Promise<CampaignSaveResult<BrandCampaignSave>>;
    if (retry) {
      submit = () => saveSession.retryPending((receipt) => {
        checkingLatest = true;
        return reconcileSavedDraft(receipt);
      });
    } else {
      try {
        // Validate and pin the actual request before it can be retried.
        const payload = saveInputFromForm(snapshot.campaign.id,
          saveSession.confirmedVersion, crypto.randomUUID(), form);
        submit = () => saveSession.save({ form, payload }, payload.requestId);
      } catch (cause) {
        setError(cause instanceof Error
          ? cause.message : "Check the campaign details and try saving again.");
        return;
      }
    }
    setBusy(true);
    setError(null);
    try {
      const result = await submit();
      if (!retry) setLastSaved(result.savedInput.form);
      const currentVersion = saveSession.confirmedVersion;
      setVersion(currentVersion);
      setRecoveredDraft(false);
      setUncertain(false);
      setStaleVersion(false);
      setMessage(currentVersion > result.version
        ? `Your save was confirmed. Version ${currentVersion} is now current.`
        : `Draft saved as version ${result.version}.`);
    } catch (cause) {
      const pending = saveSession.hasPendingResult;
      setUncertain(pending);
      const needsReload = !pending && (isStaleCampaignVersion(cause) || version !== saveSession.confirmedVersion);
      setStaleVersion(needsReload);
      setError(pending
        ? checkingLatest
          ? "Your save was confirmed. Couldn’t check the latest draft. Retry to continue."
          : "The server response is uncertain. Retry the original save to confirm it before saving newer edits."
        : needsReload
          ? "This campaign changed elsewhere. Review your edits against the latest version."
          : errorMessage(cause));
    } finally { setBusy(false); }
  }

  function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    void send(false);
  }

  function reviewLatestVersion() {
    try {
      if (dirty) saveBrandCampaignEditorDraft(window.sessionStorage, draftScope, version, form, lastSaved);
      window.location.reload();
    } catch {
      setError("Couldn’t keep these edits in this tab. They’re still on this page so you can copy them.");
    }
  }

  function finishVersionRecovery(useRecoveredEdits: boolean) {
    if (useRecoveredEdits && (!recoveryReview ||
        recoveryReview.conflicts.some(({ label }) => !recoveryChoices[label]))) return;
    if (useRecoveredEdits && recoveryReview) {
      setForm(recoveryReview.form);
      setRecoveredDraft(!sameCampaignDraftForm(recoveryReview.form, lastSaved));
    }
    setVersionRecovery(null);
    setRecoveryChoices({});
  }

  function applyCurrentEditorSnapshot(latest: CampaignSnapshot) {
    const latestVersion = latest.version.version;
    if (latestVersion > version) {
      saveSession.syncConfirmedVersion(latestVersion);
      const latestForm = formFromSnapshot(latest);
      const local = currentForm.current;
      if (!versionRecovery && !sameCampaignDraftForm(local, lastSaved)) {
        stageEditReview({ version, form: local, base: lastSaved });
      }
      setVersion(latestVersion);
      setForm(latestForm);
      setLastSaved(latestForm);
      setRecoveredDraft(false);
    }
    if (staleVersion) setError(null);
    setStaleVersion(false);
    applyCurrentPublication(latest.campaign);
  }

  async function reconcilePublication(confirmedVersion: number) {
    const latest = await loadCurrentSnapshot(Math.max(confirmedVersion, saveSession.confirmedVersion));
    if (latest.campaign.published_version === null || latest.campaign.published_version < confirmedVersion) {
      throw new Error("The current publication could not be determined.");
    }
    applyCurrentEditorSnapshot(latest);
    setPublishMessage(recoveredCampaignPublicationMessage(confirmedVersion, latest.campaign));
  }

  async function sendPublication(retry: boolean) {
    if (!workspaceOwner || draftRecovery !== "ready" || busy || publishing || uncertain
        || !publishAttemptReady || (!retry && !canPublish)) return;
    setPublishing(true);
    setPublishError(null);
    setPublishMessage(null);
    let checkingLatest = false;
    try {
      const firstPublication = publishedVersion === null;
      const confirmedVersion = retry
        ? await publishSession.retryPending((confirmed) => {
          checkingLatest = true;
          return reconcilePublication(confirmed);
        })
        : await publishSession.publish(version);
      productAnalytics?.track("campaign_published");
      setPublishUncertain(false);
      setConfirmPublish(false);
      if (!retry) {
        setCampaignState("published");
        setPublished(true);
        setPublishedVersion(confirmedVersion);
        setPublicationRevision((revision) => revision + 1);
        setPublishMessage(inviteOnly
          ? `Invite-only brief version ${confirmedVersion} is published. You can now invite eligible Creators.`
          : firstPublication
          ? `Version ${confirmedVersion} is published. Applications are open.`
          : `Version ${confirmedVersion} is live. Existing applications and deals keep their version.`);
      }
    } catch (cause) {
      const pending = publishSession.hasPendingResult;
      setPublishUncertain(pending);
      if (pending) {
        setPublishError(checkingLatest
          ? "Your publication was confirmed. Couldn’t check the current listing. Retry to continue."
          : "The publication result is uncertain. Check the original request before publishing again.");
        return;
      }
      setConfirmPublish(false);
      setPublishError(publicationErrorMessage(cause));
      if (isStaleCampaignVersion(cause) ||
          (typeof cause === "object" && cause !== null && "code" in cause && cause.code === "55000")) {
        try {
          applyCurrentEditorSnapshot(await loadCurrentSnapshot(saveSession.confirmedVersion));
          if (isStaleCampaignVersion(cause)) {
            setPublishError("The campaign changed before publication. The current version is shown below.");
          }
        } catch {
          setStaleVersion(true);
          setError("Couldn’t load the current campaign. Review the latest version to continue.");
        }
      }
    } finally { setPublishing(false); }
  }

  function openPublicationReview() {
    if (!canPublish) return;
    setConfirmPublish(true);
    requestAnimationFrame(() => {
      const confirmation = document.getElementById("campaign-publish-confirm");
      confirmation?.focus();
      confirmation?.scrollIntoView({ behavior: "smooth", block: "start" });
    });
  }

  const isPublicationFieldInvalid = (target: string) =>
    publicationActionAvailable && incompletePublicationChecks.some((check) => check.target === target);
  const text = (key: keyof CampaignDraftForm, label: string, hint?: string, id?: string) =>
    <Field label={label} hint={hint}>
      <input id={id} aria-invalid={id && isPublicationFieldInvalid(id) ? true : undefined}
        aria-describedby={id && isPublicationFieldInvalid(id) ? `campaign-check-${id}` : undefined}
        value={form[key] as string} onChange={(event) => set(key, event.target.value)} />
    </Field>;
  const area = (key: keyof CampaignDraftForm, label: string, hint?: string, id?: string) =>
    <Field label={label} hint={hint}>
      <textarea id={id} aria-invalid={id && isPublicationFieldInvalid(id) ? true : undefined}
        aria-describedby={id && isPublicationFieldInvalid(id) ? `campaign-check-${id}` : undefined}
        rows={4} value={form[key] as string}
        onChange={(event) => set(key, event.target.value)} />
    </Field>;

  return <div className={`campaign-editor role-desk role-desk--brand role-desk--${appearance} campaign-editor--${appearance} ${styles.theme} ${hasSaveFeedback ? styles.hasSaveFeedback : ""}`}>
    <header className="campaign-editor__top">
      <Link className="campaign-editor__back" href={backHref}
        aria-label="Close campaign editor and return to campaigns">← <span>Campaigns</span></Link>
      <div className="campaign-editor__brand">
        <span>{brandName}</span>
      </div>
      <div className="campaign-editor__top-actions">
        <span className="campaign-editor__top-status">{saveStatus}</span>
        {uncertain
          ? <button className="campaign-editor__retry" type="button" disabled={busy || publishing}
              onClick={() => void send(true)}>
              {busy ? "Checking save…" : "Retry save"}
            </button>
          : campaignEditable && <button className="campaign-editor__save" type="submit" form="campaign-editor-form"
              disabled={draftBlocked || busy || staleVersion || publishing || publishUncertain || !dirty}>
              {busy ? "Saving…" : dirty ? "Save changes" : "Up to date"}
            </button>}
      </div>
      {error && <div className={`${styles.topFeedback} ${styles.topFeedbackError}`} role="alert" aria-atomic="true">
        <p>{error}</p>
        {staleVersion && <button type="button" className={styles.topFeedbackAction}
          onClick={reviewLatestVersion}>Review latest version</button>}
      </div>}
      {message && <div className={`${styles.topFeedback} ${styles.topFeedbackStatus}`} role="status" aria-atomic="true">
        <p>{message}{dirty ? " Newer edits are still unsaved." : ""}</p>
      </div>}
    </header>
    <main className="campaign-editor__sheet">
      <div className="campaign-editor__heading">
        <WorkspacePageHeading className={styles.pageHeading} eyebrow={versionLabel}
          title={!campaignEditable ? "Campaign closed" : isInitialDraft ? "Set up campaign" : "Edit campaign"}
          description={!campaignEditable ? undefined : !workspaceOwner ? "Changes are saved as a draft." : pausedCampaign
          ? "This campaign is paused."
          : published && publishedVersion !== null
          ? version > publishedVersion ? `Draft ${version} has changes to publish.` : undefined
          : firstPublicDraft
            ? "Save this brief before opening applications."
            : "Save edits as a new campaign version."}/>
        {campaignEditable && recoveredDraft && <div className={styles.recoveryNotice} role="status">
          <p>Unsaved edits from this tab were restored for version {version}.</p>
          <button type="button" onClick={() => {
            setForm(lastSaved);
            setRecoveredDraft(false);
            setMessage(null);
            setError(null);
          }}>Discard restored edits</button>
        </div>}
        <div className="campaign-editor__types" data-kind={snapshot.kind}
          aria-label={`Campaign format: ${kindLabel}`}>
          <span className="is-current" aria-current="true">{kindLabel}</span>
        </div>
        {campaignEditable && workspaceOwner && publishedVersion !== null && !publishMessage && (!inviteOnly || inviteOnlyReady) && <div className={styles.publishedActions}>
          <a className={styles.applicantLink} href={publishedActionHref}>
            {publishedActionLabel}
          </a>
        </div>}
      </div>
      {publishUncertain && <section className={styles.recoveryReview} aria-labelledby="publication-recovery-heading">
        <h2 id="publication-recovery-heading">Confirm publication</h2>
        <p role="alert">{publishError ?? "Check the original request to confirm publication."}</p>
        <div className={styles.recoveryActions}>
          <button type="button" disabled={draftRecovery !== "ready" || !publishAttemptReady || busy || publishing || uncertain}
            onClick={() => void sendPublication(true)}>
            {publishing ? "Checking…" : "Check original publication"}
          </button>
        </div>
      </section>}
      {publishError && !publishUncertain && <p className="campaign-editor__notice is-error" role="alert">{publishError}</p>}
      {publishMessage && <div className={`campaign-editor__notice ${styles.publishSuccess}`} role="status">
        <p className={styles.publishSuccessText}>
          {publishMessage}{campaignEditable && (dirty || versionRecovery) ? " Newer edits remain unsaved." : ""}
        </p>
        {published && (!inviteOnly || inviteOnlyReady) && <a className={styles.applicantLink} href={publishedActionHref}>
          {publishedActionLabel}
        </a>}
      </div>}
      {campaignEditable && versionRecovery && <section className={styles.recoveryReview} aria-labelledby="campaign-recovery-heading">
        <h2 id="campaign-recovery-heading">Review unsaved edits</h2>
        {recoveryReview ? <>
          <p>Your edits started on version {versionRecovery.version}. The campaign is now on version {version}.
            {recoveryReview.conflicts.length ? " Choose which details to keep where the drafts differ."
              : " No fields conflict; your changes can be applied to the latest version."}</p>
          {recoveryReview.automaticEdits.length > 0 && <div className={styles.recoveryAutomatic}>
            <h3>Your changes to apply</h3>
            {recoveryReview.automaticEdits.map(({ label, fields }) => <section key={label}>
              <h4>{label}</h4>
              {fields.map((field) => <p key={field.label}>
                {fields.length > 1 && <strong>{field.label}: </strong>}{field.mine}
              </p>)}
            </section>)}
          </div>}
          {recoveryReview.conflicts.map(({ label, fields }, index) => <fieldset key={label}>
            <legend>{label}</legend>
            {(["saved", "mine"] as const).map((choice) => <label key={choice}>
              <input type="radio" name={`campaign-recovery-${index}`} value={choice}
                checked={recoveryChoices[label] === choice}
                onChange={() => setRecoveryChoices((current) => ({ ...current, [label]: choice }))} />
              <span><strong>{choice === "saved" ? "Latest saved version" : "My edits"}</strong>
                {fields.map((field) => <span key={field.label} className={styles.recoveryValue}>
                  {fields.length > 1 && <b>{field.label} </b>}{field[choice]}
                </span>)}
              </span>
            </label>)}
          </fieldset>)}
          <div className={styles.recoveryActions}>
            <button type="button" onClick={() => finishVersionRecovery(true)}
              disabled={recoveryReview.conflicts.some(({ label }) => !recoveryChoices[label])}>
              Apply my edits
            </button>
            <button type="button" onClick={() => finishVersionRecovery(false)}>Discard my edits</button>
          </div>
        </> : <>
          <p>This tab has edits based on a newer version. Reload to review them.</p>
          <div className={styles.recoveryActions}>
            <button type="button" onClick={reviewLatestVersion}>Review latest version</button>
            <button type="button" onClick={() => finishVersionRecovery(false)}>Discard my edits</button>
          </div>
        </>}
      </section>}
      {campaignEditable && !versionRecovery && <div className="campaign-editor__layout">
        {showPublication && !publishUncertain && <section className={styles.publicationSummary}
          aria-label="Publication readiness">
          <div className={styles.publicationSummaryCopy}>
            <strong>{pausedCampaign ? "Campaign paused"
                : staleVersion ? "Reload needed"
                : incompletePublicationChecks.length > 0
                  ? `${incompletePublicationChecks.length} ${incompletePublicationChecks.length === 1 ? "detail needs" : "details need"} attention`
                  : dirty ? "Save changes before publication" : "Ready to review"}</strong>
            <p>{pausedCampaign ? "Publishing is unavailable while this campaign is paused."
              : staleVersion ? "Use Review latest version above to continue."
                : incompletePublicationChecks.length > 0
                  ? "Complete the required details below."
                  : dirty ? "Save your latest edits to continue."
                    : "Required details are complete."}</p>
            {!pausedCampaign && !staleVersion && incompletePublicationChecks[0] && <a
              href={`#${incompletePublicationChecks[0].target}`}>
              Complete {incompletePublicationChecks[0].label.toLowerCase()}
            </a>}
          </div>
          <button type="button" className={styles.publicationReviewButton}
            disabled={!canPublish}
            onClick={openPublicationReview}>
            {pausedCampaign ? "Publication unavailable"
                : published ? "Review listing update" : "Review before publishing"}
          </button>
        </section>}
        <aside className="campaign-editor__rail">
          <nav className="campaign-editor__section-nav" aria-label="Campaign editor sections">
            <p>In this brief</p>
            <a href="#campaign-details">Campaign details</a>
            <a href="#campaign-compensation">{workspaceOwner ? "Compensation and rights" : "Rights"}</a>
            <a href="#campaign-deliverables">Deliverables</a>
            <a href="#campaign-creator-requirements">Creator requirements</a>
            <a href="#campaign-examples">Video examples</a>
            {showPublication && !publishUncertain &&
              <a href="#campaign-publish">Publication</a>}
          </nav>
        </aside>
        <form id="campaign-editor-form" aria-busy={busy || publishing} onSubmit={onSubmit}>
        <section id="campaign-details" className="campaign-editor__section"
          aria-labelledby="campaign-details-heading">
          <h2 id="campaign-details-heading">Campaign details</h2>
          <div id="campaign-outline" className={styles.editorGroup}
            aria-labelledby="campaign-outline-heading">
            <div className={styles.editorGroupHeading}>
              <div><h3 id="campaign-outline-heading">Campaign outline</h3></div>
            </div>
            {text("title", "Campaign name", undefined, "campaign-title")}
            {snapshot.kind === "meta_ads" && area("requirements", "Campaign goal",
              "State what the campaign should achieve.",
              "campaign-campaign-goal")}
            {snapshot.kind === "tiktok_shop" && <>
              {text("productName", "Product name", undefined, "campaign-product-name")}
              <Field label="TikTok Shop product URL" hint="Enter a valid product link.">
                <input id="campaign-shop-url" type="url"
                  aria-invalid={isPublicationFieldInvalid("campaign-shop-url") || undefined}
                  aria-describedby={isPublicationFieldInvalid("campaign-shop-url") ? "campaign-check-campaign-shop-url" : undefined}
                  value={form.shopProductUrl}
                  onChange={(event) => set("shopProductUrl", event.target.value)} />
              </Field>
              <Field label="Product video URL" hint="Optional">
                <input type="url" value={form.productVideoUrl}
                  onChange={(event) => set("productVideoUrl", event.target.value)} />
              </Field>
              {workspaceOwner && <div id="campaign-product-photos" tabIndex={-1}
                aria-describedby={isPublicationFieldInvalid("campaign-product-photos") ? "campaign-check-campaign-product-photos" : undefined}>
                <ShopProductGallery campaignId={snapshot.campaign.id} userId={userId}
                  paths={form.productImagePaths}
                  onChange={(paths) => set("productImagePaths", paths)} />
              </div>}
            </>}
            {snapshot.kind === "ugc" && <>
              {text("postingModel", "Posting model", "Choose whether the creator posts or delivers content only.", "campaign-posting-model")}
              {text("requiredPlatform", "Required platform")}
              <Field label="Revision rounds">
                <input type="number" min="0" step="1" value={form.revisionRounds}
                  onChange={(event) => set("revisionRounds", event.target.value)} />
              </Field>
            </>}
            {snapshot.kind === "meta_ads" && <>
              {area("creativeScope", "Creative scope", undefined, "campaign-creative-scope")}
              {workspaceOwner && <div className="campaign-editor__pair">
                <Field label="Planned Meta ad budget" hint="Optional.">
                  <input id="campaign-planned-ad-budget" type="text" inputMode="decimal"
                    aria-invalid={adBudgetAmountIssue ? true : undefined}
                    aria-describedby={adBudgetAmountIssue ? "campaign-meta-ad-budget-amount-error" : undefined}
                    value={form.plannedAdBudget}
                    onChange={(event) => set("plannedAdBudget", event.target.value)} />
                  {adBudgetAmountIssue && <small id="campaign-meta-ad-budget-amount-error"
                    className={styles.metaBudgetError} role="status" aria-live="polite">
                    {adBudgetAmountIssue}
                  </small>}
                </Field>
                <Field label="Ad budget currency">
                  <input id="campaign-ad-budget-currency" aria-invalid={adBudgetCurrencyIssue ? true : undefined}
                    aria-describedby={adBudgetCurrencyIssue ? "campaign-meta-ad-budget-currency-error" : undefined}
                    value={form.adBudgetCurrencyCode}
                    onChange={(event) => set("adBudgetCurrencyCode", event.target.value)} />
                  {adBudgetCurrencyIssue && <small id="campaign-meta-ad-budget-currency-error"
                    className={styles.metaBudgetError} role="status" aria-live="polite">
                    {adBudgetCurrencyIssue}
                  </small>}
                </Field>
              </div>}
            </>}
            {area("brief", "Campaign brief", undefined, "campaign-brief")}
          </div>
          <div id="campaign-compensation" className={styles.editorGroup} tabIndex={-1}
            aria-labelledby="campaign-compensation-heading">
            <div className={styles.editorGroupHeading}>
              <div><h3 id="campaign-compensation-heading">{workspaceOwner ? "Compensation and rights" : "Rights"}</h3></div>
            </div>
            {workspaceOwner && <>
              <div className="campaign-editor__pair">
                <Field label="Flat payout">
                  <input id="campaign-flat-pay" type="text" inputMode="decimal" value={form.flatPay}
                    onChange={(event) => set("flatPay", event.target.value)} />
                </Field>
                {text("currencyCode", "Payout currency")}
              </div>
              {area("commissionTerms", "Commission terms")}
              {area("productTerms", "Product terms")}
              {area("reimbursementTerms", "Reimbursement terms")}
            </>}
            {(snapshot.kind === "ugc" || snapshot.kind === "meta_ads") &&
              area("usageTerms", snapshot.kind === "meta_ads" ? "Ad usage and permission terms" : "Usage terms", undefined, "campaign-usage-terms")}
            {area("rightsSummary", "Rights summary")}
          </div>
          <div id="campaign-deliverables" className={styles.editorGroup}>
            <div className={styles.editorGroupHeading}>
              <div><h3>Deliverables</h3></div>
            </div>
            {area("deliverablesSummary", "Deliverables overview", undefined, "campaign-deliverables-overview")}
            <section className="campaign-editor__deliverables"
              aria-labelledby="deliverables-heading">
              <h3 id="deliverables-heading">Deliverable checklist</h3>
              {form.deliverableItems.map((item, index) => <div
                className="campaign-editor__example" key={item.id}>
                <h4>Item {index + 1}</h4>
                <Field label={`Title for item ${index + 1}`}
                  hint={item.title.trim().length === 0
                    ? "Required before saving this item."
                    : item.title.trim().length > 120 ? "Keep the title to 120 characters or fewer." : undefined}>
                  <input maxLength={120} required pattern=".*\S.*"
                    aria-invalid={item.title.trim().length === 0 || item.title.trim().length > 120 || undefined}
                    value={item.title}
                    onChange={(event) => setDeliverable(index, "title", event.target.value)} />
                </Field>
                <Field label="Instructions" hint="Optional · up to 2,000 characters">
                  <textarea maxLength={2000} rows={3} value={item.instructions}
                    onChange={(event) => setDeliverable(index, "instructions", event.target.value)} />
                </Field>
                <div className="campaign-editor__deliverable-actions">
                  <button type="button" aria-label={`Move item ${index + 1} up`} disabled={index === 0}
                    onClick={() => moveDeliverable(index, -1)}>Move up</button>
                  <button type="button" aria-label={`Move item ${index + 1} down`} disabled={index === form.deliverableItems.length - 1}
                    onClick={() => moveDeliverable(index, 1)}>Move down</button>
                  <button type="button" aria-label={`Remove item ${index + 1}`}
                    onClick={() => removeDeliverable(index)}>Remove item</button>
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
          </div>
          <div id="campaign-creator-requirements" className={styles.editorGroup}
            aria-labelledby="campaign-requirements-heading">
            <div className={styles.editorGroupHeading}>
              <div><h3 id="campaign-requirements-heading">Creator requirements</h3></div>
            </div>
            {snapshot.kind === "ugc" && <section className="campaign-editor__account-rule"
              aria-labelledby="ugc-account-requirements-heading">
              <h3 id="ugc-account-requirements-heading">Creator account eligibility</h3>
              <p>Set whether this brief is for a new or existing Creator account. These terms are shown before a Creator applies.</p>
              <Field label="Creator account type">
                <select id="campaign-creator-account-setup"
                  aria-invalid={isPublicationFieldInvalid("campaign-creator-account-setup") || undefined}
                  aria-describedby={isPublicationFieldInvalid("campaign-creator-account-setup")
                    ? "campaign-check-campaign-creator-account-setup" : undefined}
                  value={form.creatorAccountSetup}
                  onChange={(event) => {
                    const value = event.target.value;
                    set("creatorAccountSetup", value);
                    set("accountAgeMinimum", value === "existing_account" ? "none" : "");
                  }}>
                  <option value="">Choose account type</option>
                  <option value="new_account">New Creator account</option>
                  <option value="existing_account">Existing Creator account</option>
                </select>
              </Field>
              <Field label="Minimum followers" hint="Optional. Leave blank for no follower minimum.">
                <input id="campaign-follower-minimum" type="number" min="0" max="100000000" step="1"
                  inputMode="numeric" value={form.followerMinimum}
                  onChange={(event) => set("followerMinimum", event.target.value)} />
              </Field>
              {form.creatorAccountSetup === "existing_account" && <Field label="Minimum account age">
                <select id="campaign-account-age-minimum"
                  value={form.accountAgeMinimum}
                  onChange={(event) => set("accountAgeMinimum", event.target.value)}>
                  <option value="">Choose an age requirement</option>
                  <option value="none">No minimum</option>
                  <option value="3_months">At least 3 months</option>
                  <option value="6_months">At least 6 months</option>
                  <option value="1_year">At least 1 year</option>
                </select>
              </Field>}
            </section>}
            {text("accountRequirements", "Required account or platform")}
            <section className="campaign-editor__account-rule" aria-labelledby="account-rule-heading">
              <h3 id="account-rule-heading">Require two accounts from a platform</h3>
              <p>Use this when creators need two distinct, verified accounts on a platform.</p>
              <div role="group" aria-label="Platforms requiring two accounts"
                aria-describedby={incompatibleAccountPlatforms.length > 0
                  ? "campaign-two-account-warning" : undefined}>
                {multiAccountPlatformOptions(form).map((platform) => <label key={platform}>
                  <input type="checkbox"
                    checked={form.requiredTwoAccountPlatforms.includes(platform)}
                    onChange={(event) => set("requiredTwoAccountPlatforms", event.target.checked
                      ? [...form.requiredTwoAccountPlatforms, platform]
                      : form.requiredTwoAccountPlatforms.filter((item) => item !== platform))} />
                  <span>{platformLabels[platform]}</span>
                </label>)}
              </div>
              {incompatibleAccountPlatforms.length > 0 && <p id="campaign-two-account-warning"
                className={styles.accountRequirementWarning}>
                {incompatibleAccountPlatforms.map((platform) => platformLabels[platform]).join(", ")} {incompatibleAccountPlatforms.length === 1 ? "does" : "do"} not match this campaign’s platform. Uncheck {incompatibleAccountPlatforms.length === 1 ? "it" : "them"} before saving.
              </p>}
            </section>
            <Field label="Campaign due date">
              <input id="campaign-due-date" type="datetime-local"
                aria-invalid={isPublicationFieldInvalid("campaign-due-date") || undefined}
                aria-describedby={isPublicationFieldInvalid("campaign-due-date") ? "campaign-check-campaign-due-date" : undefined}
                value={form.dueAt}
                onChange={(event) => set("dueAt", event.target.value)} />
            </Field>
            {snapshot.kind !== "meta_ads" && area("requirements", "Other requirements")}
          </div>
        </section>
        <section id="campaign-examples" className="campaign-editor__section"
          aria-labelledby="campaign-examples-heading">
          <h2 id="campaign-examples-heading">Video examples</h2>
          <p>Share up to three reference links.</p>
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
        {showPublication && !publishUncertain && <section id="campaign-publish" className="campaign-editor__publish"
          aria-labelledby="campaign-publish-heading">
          <h2 id="campaign-publish-heading">{pausedCampaign ? "Campaign paused"
            : inviteOnly ? (published ? "Update invite-only brief" : "Publish invite-only brief")
              : published ? "Update listing" : "Publish listing"}</h2>
          <p>{pausedCampaign
            ? "Saved changes cannot be published while this campaign is paused."
            : inviteOnly
            ? "Publish this version so eligible Creators can receive it by invitation. Existing deals keep their version."
            : published
            ? "Publish this version to update the Creator Board. Existing applications and deals keep their version."
            : "Publish the saved version to the Creator Board and open applications."}</p>
          <div className={styles.publishReadiness}>
            {pausedCampaign ? <>
              <strong>Publishing is unavailable</strong>
              <p>Save edits as a draft. The campaign must return to Published before you can update its listing.</p>
            </> : incompletePublicationChecks.length > 0 ? <>
              <strong aria-live="polite">{incompletePublicationChecks.length} {incompletePublicationChecks.length === 1 ? "detail needs" : "details need"} attention</strong>
              <ul>{incompletePublicationChecks.map(({ label, target }) => <li id={`campaign-check-${target}`} key={label}>
                <a className={styles.publicationCheckLink} href={`#${target}`}>{label}</a>
              </li>)}</ul>
            </> : <p>Required details are present. {snapshot.kind === "tiktok_shop"
              ? "Brand verification and photo ownership are checked at publication."
              : "Brand verification is checked at publication."}</p>}
            {dirty && <p>Save your edits before publication.</p>}
          </div>
          {pausedCampaign ? <p role="status">Draft saving is available above.</p>
            : !publishAttemptReady ? <p role="status">Checking for a pending publication…</p>
          : confirmPublish ? <div id="campaign-publish-confirm" className="campaign-editor__publish-confirm" tabIndex={-1}>
            <p>{form.title.trim() || "Untitled campaign"} · {kindLabel} · version {version}</p>
            {snapshot.kind === "meta_ads" && form.requirements.trim() &&
              <p><strong>Campaign goal:</strong> {form.requirements.trim()}</p>}
            <p>{inviteOnly
              ? `Publish version ${version} for invitations? Existing deals keep their version.`
              : published
              ? `Replace the public listing with version ${version}? Existing applications and deals will keep their version.`
              : `Make saved version ${version} public and open applications?`}</p>
            <button type="button" disabled={!canPublish}
              onClick={() => void sendPublication(false)}>
              {publishing ? (published ? "Updating…" : "Publishing…")
                : (published ? "Publish update" : inviteOnly ? "Publish invite-only brief" : "Publish public listing")}
            </button>
            <button type="button" onClick={() => setConfirmPublish(false)}>Cancel</button>
          </div> : canPublish ? <button type="button" className="campaign-editor__publish-open"
            onClick={openPublicationReview}>
            Review before publishing
          </button> : null}
        </section>}
      </form>
      </div>}
      {!versionRecovery && workspaceOwner && published && !inviteOnly && <BrandCampaignIntakeControl
        campaignId={snapshot.campaign.id} userId={userId} publicationRevision={publicationRevision} />}
    </main>
    <DeskNavigation role="brand" current="Campaigns" workspaceId={workspaceId} identityName={brandName}
      ready={ready} />
  </div>;
}
