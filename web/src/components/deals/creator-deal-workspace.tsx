"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { WorkspacePageHeading } from "@/components/desks/workspace-page-heading";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  getCreatorDealWorkspace, getCreatorDealWorkspaceMedia,
  type CreatorDealWorkspace, type CreatorDealWorkspaceMedia,
} from "@/lib/supabase/creator-deal-workspace";
import type { CreatorDealStage } from "@/lib/supabase/creator-deals";
import { DealDeliverablesPanel } from "@/components/deals/deal-deliverables-panel";
import { DealPaymentStatusPanel } from "@/components/deals/deal-payment-status-panel";
import { DealReviewPanel } from "@/components/deals/deal-review-panel";
import { CreatorDealContractPanel, type CreatorAgreementProgress } from "@/components/deals/creator-deal-contract-panel";
import { CreatorCampaignPostTrackingPanel } from "@/components/deals/campaign-post-tracking";
import { CreatorDealBriefTerms } from "@/components/deals/creator-deal-brief-terms";
import styles from "./creator-deal-workspace.module.css";
import { presentDealPaymentStage } from "@/lib/payments/deal-stage";
import { creatorDealBriefTerms } from "@/lib/creator-deal-brief-terms";
import { isCampaignPostPlatform } from "@/lib/supabase/campaign-post-tracking";
import { CreatorDealWorkspaceOwnerFence } from "@/lib/creator-deal-workspace-owner";
import { accountAgeLabel, creatorAccountSetupLabel } from "@/lib/ugc-account-requirements";

const typeLabels = { tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads" };

function stageLabel(stage: CreatorDealWorkspace["deal_stage"]): string {
  const labels: Record<CreatorDealWorkspace["deal_stage"], string> = {
    accepted_or_outreach: "Accepted",
    contract_pending: "Agreement pending",
    signed_pre_start: "Signed · Before start",
    in_progress: "In progress",
    creator_marked_complete: "Completion submitted",
    brand_dispute: "Completion under review",
    approved: "Brand approved completion",
    payment_due: presentDealPaymentStage("payment_due").label,
    payment_in_progress: presentDealPaymentStage("payment_in_progress").label,
    completed: "Completed",
    read_only_archive: "Archived",
  };
  return labels[stage];
}

function stageGuidance(stage: CreatorDealWorkspace["deal_stage"]): { label: string; copy: string } {
  switch (stage) {
    case "accepted_or_outreach":
    case "contract_pending":
      return { label: "Next step", copy: "Checking agreement status…" };
    case "signed_pre_start":
      return { label: "Next step", copy: "Work submissions open when the campaign starts." };
    case "in_progress":
      return { label: "Next step", copy: "Submit each deliverable below." };
    case "creator_marked_complete":
      return { label: "Current status", copy: "Your submitted work is with the Brand for review." };
    case "brand_dispute":
      return { label: "Current status", copy: "The completion status is under review." };
    case "approved":
      return { label: "Current status", copy: "The Brand approved the submitted work." };
    case "payment_due":
      return { label: "Current status", copy: presentDealPaymentStage(stage).creatorDetail };
    case "payment_in_progress":
      return { label: "Current status", copy: presentDealPaymentStage(stage).creatorDetail };
    case "completed":
      return { label: "Current status", copy: "The deal is complete." };
    case "read_only_archive":
      return { label: "Deal history", copy: "This deal is archived. The brief and activity are read-only." };
  }
}

const agreementGuidance: Record<CreatorAgreementProgress, { copy: string; action?: string }> = {
  preparing: { copy: "The Brand is preparing the agreement." },
  review: { copy: "The Brand sent the agreement for your review.", action: "Review agreement" },
  sign: { copy: "Read the terms and sign when you’re ready.", action: "Sign agreement" },
  start: { copy: "The agreement is signed. Start when you’re ready.", action: "Start work" },
  approval: { copy: "The agreement is awaiting policy approval.", action: "View agreement status" },
  withdrawn: { copy: "The Brand withdrew the agreement.", action: "View agreement status" },
  view: { copy: "Check the agreement for the latest status.", action: "View agreement status" },
  pending: { copy: "The agreement is pending." },
  unavailable: { copy: "Agreement status is temporarily unavailable.", action: "View agreement status" },
};

function isClosedDeal(stage: CreatorDealWorkspace["deal_stage"]): boolean {
  return stage === "completed" || stage === "read_only_archive";
}

function campaignPostTrackingPlatform(workspace: CreatorDealWorkspace) {
  const ugc = workspace.ugc_details;
  if (ugc?.creator_account_setup !== "existing_account"
      || ugc.posting_model?.trim().toLowerCase() !== "creator posts to an existing account") return null;
  const platform = ugc.required_platform?.trim().toLowerCase();
  return isCampaignPostPlatform(platform) ? platform : null;
}

const progressSteps = [
  { label: "Agreement", target: "deal-agreement" },
  { label: "Work", target: "deal-deliverables" },
  { label: "Review", target: "deal-deliverables" },
  { label: "Payment", target: "deal-payment" },
] as const;

function currentProgressStep(stage: CreatorDealWorkspace["deal_stage"]): number | null {
  switch (stage) {
    case "accepted_or_outreach":
    case "contract_pending": return 0;
    case "signed_pre_start":
    case "in_progress": return 1;
    case "creator_marked_complete":
    case "brand_dispute":
    case "approved": return 2;
    case "payment_due":
    case "payment_in_progress": return 3;
    case "completed": return 4;
    case "read_only_archive": return null;
  }
}

function DealProgress({ stage }: { stage: CreatorDealWorkspace["deal_stage"] }) {
  const current = currentProgressStep(stage);
  if (current === null) return null;
  return <nav className={styles.progressTrack} aria-label="Deal stages">
    <ol>
      {progressSteps.map(({ label, target }, index) => {
        const state = index < current || stage === "completed" ? "complete"
          : index === current ? "current" : "upcoming";
        return <li className={styles.progressStep} data-state={state} key={label}>
          <a href={`#${target}`} aria-current={state === "current" ? "step" : undefined}
            aria-label={`${label}: ${state === "complete" ? "complete"
              : state === "current" ? "current step" : "upcoming"}`}>
            <span className={styles.progressMarker} aria-hidden="true">
              {state === "complete" ? "✓" : ""}
            </span>
            <strong>{label}</strong>
            <span className={styles.progressSrOnly}>{state === "complete" ? "Complete"
              : state === "current" ? "Current step" : "Upcoming"}</span>
          </a>
        </li>;
      })}
    </ol>
  </nav>;
}

function DealStageGuidance({ stage, dealId, chatReady, roomReady, agreementProgress }: {
  stage: CreatorDealWorkspace["deal_stage"];
  dealId: string;
  chatReady: boolean;
  roomReady: boolean;
  agreementProgress: CreatorAgreementProgress | null;
}) {
  const guidance = stageGuidance(stage);
  const awaitingAgreement = stage === "accepted_or_outreach" || stage === "contract_pending";
  const agreement = agreementProgress && (awaitingAgreement
    || (stage === "signed_pre_start" && agreementProgress !== "preparing" && agreementProgress !== "pending"))
    ? agreementGuidance[agreementProgress] : null;
  const workStarted = stage === "in_progress";
  const canReviewWork = ["creator_marked_complete", "brand_dispute", "approved",
    "payment_due", "payment_in_progress", "completed", "read_only_archive"].includes(stage);
  const conversationHref = chatReady ? `/deals/${dealId}/messages`
    : roomReady ? `/deals/${dealId}/room` : null;
  const contactAction = stage === "accepted_or_outreach" || stage === "contract_pending"
    ? chatReady
      ? { href: `/deals/${dealId}/messages`, label: "Message the Brand" }
      : roomReady
        ? { href: `/deals/${dealId}/room`, label: "Open campaign room" }
        : null
    : null;
  const action = workStarted || canReviewWork
    ? { href: stage === "approved" || stage === "payment_due" || stage === "payment_in_progress"
      ? "#deal-payment" : "#deal-deliverables",
      label: stage === "in_progress" ? "Open deliverables"
        : stage === "approved" || stage === "payment_due" || stage === "payment_in_progress" ? "View payment status"
          : "View deliverables" }
    : agreement
      ? agreement.action ? { href: "#deal-agreement", label: agreement.action } : null
    : stage === "signed_pre_start"
      ? { href: "#deal-deliverables", label: "View deliverables" }
    : awaitingAgreement ? null
    : conversationHref ? { href: conversationHref, label: chatReady ? "Message the Brand" : "Open campaign room" }
      : null;
  return <div className={`${styles.workflowSummary} ${currentProgressStep(stage) === null
    ? styles.workflowSummaryArchived : ""}`}>
    <DealProgress stage={stage} />
    <aside className={`creator-workspace__notice ${styles.nextStep}`} aria-label={guidance.label}>
      <p className={styles.sectionEyebrow}>{guidance.label}</p>
      <p className={styles.nextStepCopy} aria-live="polite">{agreement?.copy ?? guidance.copy}</p>
      {(action || contactAction) && <div className={styles.guidanceActions}>
        {action && <Link className={styles.guidanceAction} href={action.href}>
          {action.label}<span aria-hidden="true">→</span>
        </Link>}
        {contactAction && <Link className={styles.guidanceContact} href={contactAction.href}>
          {contactAction.label}
        </Link>}
      </div>}
    </aside>
  </div>;
}

function hasBriefDetails(workspace: CreatorDealWorkspace): boolean {
  const ugc = workspace.ugc_details;
  return Boolean(workspace.brief || workspace.requirements || workspace.deliverables_summary ||
    workspace.rights_summary || workspace.account_requirements ||
    workspace.required_two_account_platforms.length || workspace.examples.length ||
    workspace.shop_images.length || (ugc && (ugc.creator_account_setup ||
      ugc.follower_minimum !== null || ugc.account_age_minimum || ugc.posting_model ||
      ugc.required_platform || ugc.revision_rounds !== null || ugc.usage_terms)));
}

function hasUGCDetails(workspace: CreatorDealWorkspace): boolean {
  const ugc = workspace.ugc_details;
  return Boolean(ugc && (ugc.creator_account_setup || ugc.follower_minimum !== null ||
    ugc.account_age_minimum || ugc.posting_model || ugc.required_platform ||
    ugc.revision_rounds !== null || ugc.usage_terms));
}

function safeHttpsUrl(value: string | null): string | null {
  if (!value) return null;
  try {
    const url = new URL(value);
    return url.protocol === "https:" ? url.toString() : null;
  } catch { return null; }
}

function ExampleLink({ href, label }: { href: string; label: string }) {
  const safe = safeHttpsUrl(href);
  return safe ? <a href={safe} target="_blank" rel="noopener noreferrer">{label}</a> : null;
}

function ProductImage({ url, index, onRetry }: {
  url: string; index: number; onRetry: () => void;
}) {
  const [failed, setFailed] = useState(false);
  if (failed) return <div className="creator-workspace__product-fallback" role="status">
    <p>Product image {index + 1} couldn’t load.</p>
    <button type="button" onClick={onRetry}>Retry image</button>
  </div>;
  return <img className="creator-workspace__product" src={url}
    alt={`Campaign product ${index + 1}`} onError={() => setFailed(true)} />;
}

export function CreatorDealWorkspaceView({ dealId, userId, identityName, chatReady, roomReady,
  deskReady = false, boardReady = false, communityReady = false, reviewsReady = false,
  disputesReady = false, disputeNotificationId, appearance = "system" }: {
  dealId: string; userId: string; chatReady: boolean; roomReady: boolean;
  identityName: string;
  deskReady?: boolean; boardReady?: boolean; communityReady?: boolean;
  reviewsReady?: boolean;
  disputesReady?: boolean;
  disputeNotificationId?: string;
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [workspace, setWorkspace] = useState<CreatorDealWorkspace | null>(null);
  const [media, setMedia] = useState<CreatorDealWorkspaceMedia | null>(null);
  const [mediaState, setMediaState] = useState<"idle" | "loading" | "ready" | "error">("idle");
  const [state, setState] = useState<"loading" | "ready" | "missing" | "error">("loading");
  const [retry, setRetry] = useState(0);
  const [mediaRequest, setMediaRequest] = useState(0);
  const [mediaRetry, setMediaRetry] = useState(0);
  const [refreshing, setRefreshing] = useState(false);
  const [refreshError, setRefreshError] = useState(false);
  const [agreementRefresh, setAgreementRefresh] = useState(0);
  const [agreement, setAgreement] = useState<{ dealId: string; progress: CreatorAgreementProgress } | null>(null);
  const [completionReady, setCompletionReady] = useState<{
    dealId: string; stage?: CreatorDealWorkspace["deal_stage"]; ready: boolean;
  } | null>(null);
  const workspaceRef = useRef<CreatorDealWorkspace | null>(null);
  const mediaGeneration = useRef(0);
  const ownerFence = useRef(new CreatorDealWorkspaceOwnerFence());
  const [authSessionOwnerId, setAuthSessionOwnerId] = useState<string | null | undefined>(undefined);
  const expectedOwnerId = userId.toLowerCase();
  const authMatchesOwner = authSessionOwnerId === expectedOwnerId;

  useEffect(() => {
    const { data: { subscription } } = client.auth.onAuthStateChange((_event, session) => {
      const changed = ownerFence.current.setOwner(session?.user.id ?? null);
      const nextOwnerId = ownerFence.current.currentOwnerId;
      setAuthSessionOwnerId(nextOwnerId);
      if (!changed) return;

      // Drop the previous Creator's private workspace and invalidate pending
      // workspace/media reads before React can render another owner's route.
      mediaGeneration.current += 1;
      workspaceRef.current = null;
      setWorkspace(null);
      setMedia(null);
      setMediaState("idle");
      setAgreement(null);
      setRefreshing(false);
      setRefreshError(false);
      setState(nextOwnerId === expectedOwnerId ? "loading" : "error");
    });
    return () => subscription.unsubscribe();
  }, [client, expectedOwnerId]);

  useEffect(() => {
    const read = ownerFence.current.begin(expectedOwnerId);
    if (!read) return;
    let active = true;
    const normalizedDealId = dealId.toLowerCase();
    const hasCachedWorkspace = workspaceRef.current?.deal_id === normalizedDealId;
    if (hasCachedWorkspace) {
      setRefreshing(true);
      setRefreshError(false);
    } else {
      setState("loading");
      setWorkspace(null);
      workspaceRef.current = null;
      setMedia(null);
      setMediaState("idle");
      setAgreement(null);
      setRefreshing(false);
      setRefreshError(false);
    }
    getCreatorDealWorkspace(client, dealId).then((result) => {
      if (!active || !ownerFence.current.isCurrent(read, expectedOwnerId)) return;
      if (!result) {
        workspaceRef.current = null;
        setWorkspace(null);
        setMedia(null);
        setMediaState("idle");
        setAgreement(null);
        setState("missing");
        setRefreshing(false);
        return;
      }
      workspaceRef.current = result;
      setWorkspace(result);
      setState("ready");
      setRefreshing(false);
      setRefreshError(false);
      setMediaRequest((current) => current + 1);
    }).catch(() => {
      if (!active || !ownerFence.current.isCurrent(read, expectedOwnerId)) return;
      setRefreshing(false);
      if (hasCachedWorkspace) {
        setState("ready");
        setRefreshError(true);
      } else {
        setState("error");
      }
    }).finally(() => {
      if (hasCachedWorkspace && active && ownerFence.current.isCurrent(read, expectedOwnerId)
          && workspaceRef.current?.deal_id === normalizedDealId) {
        setAgreementRefresh((current) => current + 1);
      }
    });
    return () => { active = false; };
  }, [client, dealId, expectedOwnerId, retry, authSessionOwnerId]);

  useEffect(() => {
    const read = ownerFence.current.begin(expectedOwnerId);
    const source = workspaceRef.current;
    if (!read || state !== "ready" || !source || source.deal_id !== dealId.toLowerCase()) return;
    let active = true;
    const current = ++mediaGeneration.current;
    setMediaState("loading");
    getCreatorDealWorkspaceMedia(client, source).then((signed) => {
      if (!active || mediaGeneration.current !== current
          || !ownerFence.current.isCurrent(read, expectedOwnerId)) return;
      setMedia(signed);
      setMediaState("ready");
    }, () => {
      if (!active || mediaGeneration.current !== current
          || !ownerFence.current.isCurrent(read, expectedOwnerId)) return;
      setMediaState("error");
    });
    return () => { active = false; };
  }, [client, dealId, expectedOwnerId, mediaRequest, mediaRetry, state, authSessionOwnerId]);

  const closed = workspace ? isClosedDeal(workspace.deal_stage) : false;
  const briefTerms = workspace ? creatorDealBriefTerms(workspace) : [];
  const trackingPlatform = workspace ? campaignPostTrackingPlatform(workspace) : null;
  const expectedDealId = dealId.toLowerCase();
  const updateDealStage = useCallback((nextStage: CreatorDealStage) => {
    setWorkspace((current) => current?.deal_id === expectedDealId && current.deal_stage !== nextStage
      ? { ...current, deal_stage: nextStage } : current);
  }, [expectedDealId]);
  const updateAgreementProgress = useCallback((progress: CreatorAgreementProgress) => {
    if (ownerFence.current.currentOwnerId !== expectedOwnerId
        || workspaceRef.current?.deal_id !== expectedDealId) return;
    setAgreement({ dealId: expectedDealId, progress });
  }, [expectedDealId, expectedOwnerId]);
  const refreshDeal = useCallback(() => {
    if (refreshing) return;
    setRefreshing(true);
    setRefreshError(false);
    setRetry((current) => current + 1);
  }, [refreshing]);

  return <div className={`role-desk role-desk--creator role-desk--${appearance}`}>
    <main className={`creator-workspace creator-workspace--${appearance} ${styles.workspace}`}>
    <header className={`creator-workspace__header ${styles.header}`}>
      <Link href="/deals" aria-label="Back to my deals"><span aria-hidden="true">←</span> My deals</Link>
    </header>
    <div className={`creator-workspace__body ${styles.body}`} aria-busy={state === "loading" || authSessionOwnerId === undefined}>
      {authSessionOwnerId === undefined && <p className="creator-workspace__state" role="status">Checking your account…</p>}
      {authSessionOwnerId !== undefined && !authMatchesOwner && <div className="creator-workspace__state" role="alert">
        <p>This deal is available only to the Creator account that accepted it.</p>
        {authSessionOwnerId
          ? <><p>Switch accounts to continue.</p>
            <SignOutControl destination="/auth?mode=signin" placement="inline" /></>
          : <Link href="/auth?mode=signin">Sign in to the correct Creator account</Link>}
      </div>}
      {authMatchesOwner && (state === "loading" || (state === "ready" && workspace?.deal_id !== dealId.toLowerCase()))
        && <p className="creator-workspace__state" role="status">Loading deal…</p>}
      {authMatchesOwner && state === "error" && <div className="creator-workspace__state" role="alert">
        <p>Couldn’t load this deal. Check your connection and try again.</p>
        <button type="button" onClick={() => setRetry((current) => current + 1)}>Try again</button>
      </div>}
      {authMatchesOwner && state === "missing" && <div className="creator-workspace__state" role="status">
        <p>This deal isn’t available.</p><Link href="/deals">Back to my deals</Link>
      </div>}
      {authMatchesOwner && state === "ready" && workspace && workspace.deal_id === dealId.toLowerCase() && <>
        <section className={styles.hero} aria-labelledby="deal-workspace-heading">
          <div className="creator-workspace__identity">
            {media?.brandAvatarUrl && <span className="creator-workspace__avatar" aria-hidden="true">
              <img src={media.brandAvatarUrl} alt="" />
            </span>}
            <div>
              <p>{workspace.brand_display_name} <span>@{workspace.brand_handle}</span></p>
              <small>{typeLabels[workspace.campaign_type]}</small>
            </div>
          </div>
          <WorkspacePageHeading id="deal-workspace-heading" className={styles.heroHeading}
            title={workspace.title || "Campaign workspace"}/>
          <div className={styles.heroMeta}>
            <p className="creator-workspace__stage" data-stage={workspace.deal_stage}>
              {stageLabel(workspace.deal_stage)}
            </p>
            <p className="creator-workspace__origin">
              {workspace.deal_origin === "brand_outreach" ? "Brand outreach" : "Accepted application"}
              {" · "}{new Date(workspace.accepted_at).toLocaleDateString()}
            </p>
            {workspace.due_at && <p className="creator-workspace__origin">
              Due <time dateTime={workspace.due_at}>{new Date(workspace.due_at).toLocaleDateString(undefined,
                { year: "numeric", month: "short", day: "numeric" })}</time>
            </p>}
            <button className={styles.refreshDeal} type="button" disabled={refreshing}
              aria-busy={refreshing} onClick={refreshDeal}>
              {refreshing ? "Refreshing…" : refreshError ? "Try again" : "Refresh deal"}
            </button>
          </div>
          {refreshing && <p className={styles.refreshStatus} role="status">
            Refreshing deal details…
          </p>}
          {refreshError && <p className={styles.refreshError} role="alert">
            Couldn’t refresh. Showing the last loaded deal details.
          </p>}
          <DealStageGuidance stage={workspace.deal_stage} dealId={workspace.deal_id}
            chatReady={chatReady} roomReady={roomReady}
            agreementProgress={agreement?.dealId === workspace.deal_id ? agreement.progress : null} />
        </section>

        <div className={styles.workspaceGrid}>
          <section id="campaign-brief" className={`creator-workspace__section ${styles.briefSection}`}
            aria-labelledby="deal-brief-heading">
            <div className="creator-workspace__section-heading">
              <div>
                <h2 id="deal-brief-heading">Campaign brief</h2>
              </div>
              <span>Version {workspace.campaign_version}</span>
            </div>
            {workspace.brief && <p className="creator-workspace__text">{workspace.brief}</p>}
            {workspace.requirements && <div className="creator-workspace__field">
              <h3>{workspace.campaign_type === "meta_ads" ? "Campaign goal" : "Requirements"}</h3>
              <p>{workspace.requirements}</p>
            </div>}
            {workspace.deliverables_summary && <div className="creator-workspace__field">
              <h3>Deliverables overview</h3><p>{workspace.deliverables_summary}</p>
            </div>}
            <CreatorDealBriefTerms groups={briefTerms} heading="h3" className="creator-workspace__field" />
            {workspace.rights_summary && <div className="creator-workspace__field">
              <h3>Usage and rights</h3><p>{workspace.rights_summary}</p>
            </div>}
            {workspace.account_requirements && <div className="creator-workspace__field">
              <h3>Account requirements</h3><p>{workspace.account_requirements}</p>
            </div>}
            {hasUGCDetails(workspace) && workspace.ugc_details && <div className="creator-workspace__field">
              <h3>UGC requirements</h3>
              {workspace.ugc_details.creator_account_setup && <p>
                Creator account: {creatorAccountSetupLabel(workspace.ugc_details.creator_account_setup)}
              </p>}
              {workspace.ugc_details.follower_minimum !== null &&
                workspace.ugc_details.follower_minimum !== undefined && <p>
                Minimum followers: {new Intl.NumberFormat("en-US").format(
                  workspace.ugc_details.follower_minimum,
                )}
              </p>}
              {workspace.ugc_details.account_age_minimum && <p>
                Minimum account age: {accountAgeLabel(workspace.ugc_details.account_age_minimum)}
              </p>}
              {workspace.ugc_details.posting_model && <p>
                Posting model: {workspace.ugc_details.posting_model}
              </p>}
              {workspace.ugc_details.required_platform && <p>
                Platform: {workspace.ugc_details.required_platform}
              </p>}
              {workspace.ugc_details.revision_rounds !== null &&
                <p>Revision rounds: {workspace.ugc_details.revision_rounds}</p>}
              {workspace.ugc_details.usage_terms && <p>
                Usage terms: {workspace.ugc_details.usage_terms}
              </p>}
            </div>}
            {workspace.required_two_account_platforms.length > 0 && <div className="creator-workspace__field">
              <h3>Required verified accounts</h3>
              <p>Two accounts each on {workspace.required_two_account_platforms.map((platform) => ({
                tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
                facebook: "Facebook", youtube: "YouTube",
              })[platform]).join(", ")}.</p>
            </div>}
            {media?.shopImageUrls.map((url, index) => <ProductImage key={`${url}-${index}-${mediaRetry}`}
              url={url} index={index} onRetry={() => setMediaRetry((current) => current + 1)} />)}
            {workspace.examples.length > 0 && <div className="creator-workspace__field">
              <h3>Examples</h3>
              <ul>{workspace.examples.map((example) => <li key={example.position}>
                {example.reference_url && <ExampleLink href={example.reference_url}
                  label={`Open example ${example.position}`} />}
                {example.note && <p>{example.note}</p>}
              </li>)}</ul>
            </div>}
            {!hasBriefDetails(workspace) && briefTerms.length === 0 && <p className="creator-workspace__muted">
              No additional brief details are available. See Deliverables for the work items.
            </p>}
            {workspace.shop_images.length > 0 && mediaState === "loading" &&
              <p className={styles.mediaStatus} role="status">
                {media ? "Checking product photos…" : "Loading product photos…"}
              </p>}
            {workspace.shop_images.length > 0 && mediaState === "error" &&
              <div className="creator-workspace__product-fallback" role="alert">
                <p>{media
                  ? "Couldn’t update product photos. Showing the last loaded photos."
                  : "Product photos couldn’t load."}</p>
                <button type="button" onClick={() => setMediaRetry((current) => current + 1)}>
                  Try again
                </button>
              </div>}
            {workspace.shop_images.length > 0 && mediaState === "ready" && media
                && media.shopImageUrls.length < workspace.shop_images.length &&
              <div className="creator-workspace__product-fallback" role="alert">
                <p>{media.shopImageUrls.length > 0
                  ? "Some product photos couldn’t load."
                  : "Product photos couldn’t load."}</p>
                <button type="button" onClick={() => setMediaRetry((current) => current + 1)}>
                  Try again
                </button>
              </div>}
          </section>

          <div className={styles.workflowRail}>
            <div id="deal-agreement" className={styles.statusAnchor}>
              <CreatorDealContractPanel dealId={workspace.deal_id} userId={userId}
                stage={workspace.deal_stage} refreshVersion={agreementRefresh}
                onStageChange={updateDealStage} onProgressChange={updateAgreementProgress} />
            </div>
            <div id="deal-deliverables" className={styles.statusAnchor}>
              <DealDeliverablesPanel dealId={workspace.deal_id} userId={userId}
                role="creator" stage={workspace.deal_stage}
                appearance={appearance} onCompletionReadyChange={setCompletionReady} />
            </div>
            {trackingPlatform && <CreatorCampaignPostTrackingPanel
              key={`${workspace.deal_id}:${trackingPlatform}`}
              dealID={workspace.deal_id} userID={userId} platform={trackingPlatform}
              canLink={["signed_pre_start", "in_progress", "creator_marked_complete", "brand_dispute"]
                .includes(workspace.deal_stage)} />}
            <div id="deal-payment" className={styles.statusAnchor}>
              <DealPaymentStatusPanel dealId={workspace.deal_id} userId={userId}
                role="creator" initialStage={workspace.deal_stage}
                onStageChange={updateDealStage} disputesReady={disputesReady}
                creatorCompletionReady={completionReady?.dealId === workspace.deal_id
                  && completionReady.stage === workspace.deal_stage && completionReady.ready}
                disputeNotificationId={disputeNotificationId} />
            </div>

            {reviewsReady && workspace.deal_stage === "completed" && <DealReviewPanel
              key={`${userId}:${workspace.deal_id}`} dealId={workspace.deal_id} userId={userId} role="creator" />}

            {(chatReady || roomReady) && (
              <section id="deal-messages" className={`creator-workspace__section ${styles.messageSection}`}
                aria-labelledby="deal-next-heading">
                <div className="creator-workspace__section-heading">
                  <h2 id="deal-next-heading">{closed ? "Deal history" : "Messages"}</h2>
                </div>
                <div className="creator-workspace__links">
                  {chatReady && <Link href={`/deals/${workspace.deal_id}/messages`}>
                    <span className={styles.messageLinkCopy}>
                      <strong>{closed ? "Conversation history" : "Conversation"}</strong>
                    </span>
                    <span className={styles.messageLinkAction}>Open <span aria-hidden="true">→</span></span>
                  </Link>}
                  {roomReady && <Link href={`/deals/${workspace.deal_id}/room`}>
                    <span className={styles.messageLinkCopy}>
                      <strong>{closed ? "Campaign room history" : "Campaign room"}</strong>
                    </span>
                    <span className={styles.messageLinkAction}>Open <span aria-hidden="true">→</span></span>
                  </Link>}
                </div>
              </section>
            )}
          </div>
        </div>
      </>}
    </div>
    </main>
    <DeskNavigation role="creator" current="Deals" identityName={identityName} showWordmark
      ready={{ Desk: deskReady, Board: boardReady, Community: communityReady, Deals: true }} />
  </div>;
}
