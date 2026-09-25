"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { CampaignDraftCreateSession } from "@/lib/campaign-draft-save";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  listBrandCampaignSummaries,
  type BrandCampaignCursor,
  type BrandCampaignPage,
  type BrandCampaignSummary,
} from "@/lib/supabase/brand-campaign-summaries";
import { createCampaignDraft, type CampaignType } from "@/lib/supabase/campaigns";

const kinds: { key: CampaignType; label: string }[] = [
  { key: "tiktok_shop", label: "TikTok Shop" },
  { key: "ugc", label: "UGC" },
  { key: "meta_ads", label: "Meta Ads" },
];

export function BrandNavIcon({ name }: { name: string }) {
  const paths: Record<string, React.ReactNode> = {
    Desk: <><path d="M3 10 12 3l9 7v10a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z"/><path d="M9 21v-7h6v7"/></>,
    Campaigns: <><rect x="3" y="4" width="18" height="16" rx="3"/><path d="M7 9h10M7 13h7M7 17h5"/></>,
    Creators: <><circle cx="9" cy="8" r="3"/><path d="M3 20v-2a5 5 0 0 1 10 0v2M16 5a3 3 0 0 1 0 6M17 14a5 5 0 0 1 4 5v1"/></>,
    Contracts: <><path d="M6 2h9l4 4v16H6zM15 2v5h4M9 12h7M9 16h7"/></>,
    Inbox: <><path d="M4 5h16v14H4zM4 14h5l2 3h2l2-3h5"/></>,
  };
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor"
    strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {paths[name]}
  </svg>;
}

export type BrandCampaignServices = {
  list: (workspaceId: string, before: BrandCampaignCursor | null) => Promise<BrandCampaignPage>;
  create: (workspaceId: string, kind: CampaignType, requestId: string) => Promise<string>;
};

function money(minor: number | null, currency: string | null): string | null {
  if (minor === null || !currency || !Number.isSafeInteger(minor) || minor < 0) return null;
  try {
    const formatter = new Intl.NumberFormat(undefined, { style: "currency", currency });
    const digits = formatter.resolvedOptions().maximumFractionDigits ?? 2;
    return formatter.format(minor / (10 ** digits));
  } catch { return null; }
}

function compensation(summary: BrandCampaignSummary): string {
  const flat = money(summary.flat_pay_minor, summary.currency_code);
  return [flat ? `${flat} flat` : null, summary.commission_terms,
    summary.product_terms, summary.reimbursement_terms]
    .filter((part): part is string => !!part?.trim()).join(" · ") || "Compensation not set";
}

function stateLabel(summary: BrandCampaignSummary): string {
  const labels: Record<BrandCampaignSummary["campaign_state"], string> = {
    draft: "Draft", pending_checks: "Pending checks", published: "Published",
    paused: "Paused", filled_or_closed: "Filled or closed", archived: "Archived",
    removed: "Removed",
  };
  return labels[summary.campaign_state];
}

export function ConnectedBrandCampaigns({ workspaceId, brandName, inboxReady = false,
  creatorsReady = false }: {
  workspaceId: string; brandName: string; inboxReady?: boolean;
  creatorsReady?: boolean;
}) {
  const services = useMemo<BrandCampaignServices>(() => {
    const client = createBrowserSupabaseClient();
    return {
      list: (id, before) => listBrandCampaignSummaries(client, id, before),
      create: (id, kind, requestId) => createCampaignDraft(client, {
        workspaceId: id, kind, visibility: "public", requestId,
      }),
    };
  }, []);
  return <BrandCampaigns workspaceId={workspaceId} brandName={brandName}
    services={services} inboxReady={inboxReady} creatorsReady={creatorsReady} />;
}

export function BrandCampaigns({ workspaceId, brandName, services, inboxReady = false,
  creatorsReady = false }: {
  workspaceId: string;
  brandName: string;
  services: BrandCampaignServices;
  inboxReady?: boolean;
  creatorsReady?: boolean;
}) {
  const [campaigns, setCampaigns] = useState<BrandCampaignSummary[]>([]);
  const [cursor, setCursor] = useState<BrandCampaignCursor | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error">("loading");
  const [retry, setRetry] = useState(0);
  const [selected, setSelected] = useState<BrandCampaignSummary | null>(null);
  const [creating, setCreating] = useState<CampaignType | "retry" | null>(null);
  const [createUncertain, setCreateUncertain] = useState(false);
  const [createError, setCreateError] = useState<string | null>(null);
  const generation = useRef(0);
  const dialogRef = useRef<HTMLDialogElement>(null);
  const createSession = useMemo(() => new CampaignDraftCreateSession<CampaignType>(
    ({ input, requestId }) => services.create(workspaceId, input, requestId),
  ), [services, workspaceId]);

  useEffect(() => {
    if (selected && dialogRef.current && !dialogRef.current.open) {
      dialogRef.current.showModal();
    }
  }, [selected]);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    services.list(workspaceId, null).then((page) => {
      if (!active || current !== generation.current) return;
      setCampaigns(page.campaigns);
      setCursor(page.nextCursor);
      setState("ready");
    }, () => {
      if (active && current === generation.current) setState("error");
    });
    return () => { active = false; };
  }, [workspaceId, services, retry]);

  async function loadMore() {
    if (!cursor || state === "more") return;
    const current = generation.current;
    setState("more");
    try {
      const page = await services.list(workspaceId, cursor);
      if (current !== generation.current) return;
      setCampaigns((previous) => {
        const seen = new Set(previous.map((campaign) => campaign.campaign_id));
        return [...previous, ...page.campaigns.filter((campaign) => !seen.has(campaign.campaign_id))];
      });
      setCursor(page.nextCursor);
      setState("ready");
    } catch {
      if (current === generation.current) setState("more_error");
    }
  }

  async function createDraft(kind: CampaignType | null) {
    if (creating) return;
    setCreating(kind ?? "retry");
    setCreateError(null);
    try {
      const id = kind ? await createSession.create(kind) : await createSession.retryPending();
      window.location.assign(`/brand/campaigns/${encodeURIComponent(id)}/edit?workspace=${encodeURIComponent(workspaceId)}`);
    } catch (cause) {
      const pending = createSession.hasPendingResult;
      setCreateUncertain(pending);
      setCreateError(pending
        ? "Creation may have succeeded. Retry the same request to find the draft before creating another."
        : cause instanceof Error ? cause.message : "Campaign draft could not be created.");
    } finally { setCreating(null); }
  }

  const activePublicKinds = new Set(campaigns.filter((campaign) =>
    campaign.visibility === "public" &&
    ["published", "paused"].includes(campaign.campaign_state),
  ).map((campaign) => campaign.campaign_type));

  return <div className="brand-campaigns">
    <header className="brand-campaigns__header">
      <img src="/cosign-wordmark.png" alt="Cosign" />
      <span>{brandName}</span>
    </header>
    <main className="brand-campaigns__main">
      <h1>Campaigns</h1>
      <p className="brand-campaigns__lede">Manage your TikTok Shop, UGC, and Meta Ads listings.</p>
      <div className="brand-campaigns__create" aria-label="Create campaign draft">
        {kinds.map(({ key, label }) => <button key={key} type="button"
          disabled={!!creating || createUncertain}
          onClick={() => void createDraft(key)}>
          {creating === key ? "Creating…" : `New ${label} draft`}
        </button>)}
      </div>
      {createError && <p className="brand-campaigns__create-error" role="alert">{createError}</p>}
      {createUncertain && <button className="brand-campaigns__create-retry" type="button"
        disabled={!!creating} onClick={() => void createDraft(null)}>
        {creating ? "Checking…" : "Retry original creation"}
      </button>}
      {state === "ready" && !cursor && <p className="brand-campaigns__fill">
        {activePublicKinds.size === 3 ? "All categories filled"
          : `${activePublicKinds.size} of 3 public categories active`}
      </p>}
      {state === "loading" && <p className="brand-campaigns__message">Loading campaigns…</p>}
      {state === "error" && <div className="brand-campaigns__message" role="alert">
        <p>Campaigns could not load.</p>
        <button onClick={() => { setState("loading"); setRetry((value) => value + 1); }}>Try again</button>
      </div>}
      {state !== "loading" && state !== "error" && campaigns.length === 0 &&
        <p className="brand-campaigns__message">No campaigns yet.</p>}
      {state !== "loading" && state !== "error" && kinds.map(({ key, label }) => {
        const entries = campaigns.filter((campaign) => campaign.campaign_type === key);
        if (entries.length === 0) return null;
        return <section className="brand-campaigns__group" key={key} aria-label={label}>
          <h2>{label}</h2>
          <div className="brand-campaigns__cards">{entries.map((campaign) =>
            <article className={`brand-campaigns__card brand-campaigns__card--${key}`}
              key={campaign.campaign_id}>
              <div className="brand-campaigns__strip">
                <span>{campaign.visibility === "invite_only" ? "Invite-only" : label}</span>
                <span>{stateLabel(campaign)}</span>
              </div>
              <div className="brand-campaigns__card-body">
                <h3>{campaign.title || "Untitled draft"}</h3>
                {campaign.published_version !== null &&
                  campaign.latest_version > campaign.published_version &&
                  <p className="brand-campaigns__draft-note">Unpublished changes saved
                    {campaign.latest_draft_title !== campaign.title &&
                      campaign.latest_draft_title && <>: {campaign.latest_draft_title}</>}
                  </p>}
                <p className="brand-campaigns__pay">{compensation(campaign)}</p>
                {campaign.deliverables_summary &&
                  <p className="brand-campaigns__summary">{campaign.deliverables_summary}</p>}
                <div className="brand-campaigns__card-footer">
                  <span>{campaign.applicant_count} applicants</span>
                  <span>{campaign.pending_review_count} to review</span>
                  <button type="button" onClick={() => setSelected(campaign)}>Manage</button>
                </div>
              </div>
            </article>)}</div>
        </section>;
      })}
      {cursor && <button type="button" className="brand-campaigns__more"
        disabled={state === "more"} onClick={loadMore}>
        {state === "more" ? "Loading more…" : state === "more_error"
          ? "Retry loading more" : "Load more"}
      </button>}
    </main>
    <nav className="brand-campaigns__nav" aria-label="Brand navigation">
      {["Desk", "Campaigns", "Creators", "Contracts", "Inbox"].map((name) =>
        name === "Inbox" && inboxReady
          ? <Link key={name} href={`/brand/inbox?workspace=${encodeURIComponent(workspaceId)}`}>
              <BrandNavIcon name={name}/><span>{name}</span>
            </Link>
          : name === "Creators" && creatorsReady
          ? <Link key={name} href={`/brand/creators?workspace=${encodeURIComponent(workspaceId)}`}>
              <BrandNavIcon name={name}/><span>{name}</span>
            </Link>
          : <span key={name} className={name === "Campaigns" ? "is-current" : "is-unavailable"}
              aria-current={name === "Campaigns" ? "page" : undefined}>
              <BrandNavIcon name={name}/><span>{name}</span>
            </span>)}
    </nav>
    {selected && <dialog ref={dialogRef} className="brand-campaigns__sheet"
      aria-labelledby="brand-campaign-sheet-title" onClose={() => setSelected(null)}>
        <button type="button" className="brand-campaigns__close"
          aria-label="Close campaign summary" onClick={() => dialogRef.current?.close()}>×</button>
        <p className="brand-campaigns__sheet-type">
          {kinds.find((kind) => kind.key === selected.campaign_type)?.label}
        </p>
        <h2 id="brand-campaign-sheet-title">{selected.title || "Untitled draft"}</h2>
        <strong>{compensation(selected)}</strong>
        <div className="brand-campaigns__tiles">
          <p><strong>{stateLabel(selected)}</strong><span>Listing</span></p>
          <p><strong>{selected.applicant_count}</strong><span>Applicants</span></p>
          <p><strong>{selected.pending_review_count}</strong><span>To review</span></p>
        </div>
        <div className="brand-campaigns__deliverables">
          <h3>Deliverables</h3>
          <p>{selected.deliverables_summary || "Not set in this draft."}</p>
        </div>
        {selected.published_version === null && <p className="brand-campaigns__unavailable">
          Applicants will appear after this campaign is published.
        </p>}
        <div className="brand-campaigns__actions">
          <a href={`/brand/campaigns/${encodeURIComponent(selected.campaign_id)}/edit?workspace=${encodeURIComponent(workspaceId)}`}>Edit listing</a>
          {selected.published_version === null ? <button type="button" disabled>See applicants</button>
            : <a className="brand-campaigns__applicant-link"
              href={`/brand/campaigns/${encodeURIComponent(selected.campaign_id)}/applicants?workspace=${encodeURIComponent(workspaceId)}`}>
                See applicants
              </a>}
        </div>
    </dialog>}
  </div>;
}
