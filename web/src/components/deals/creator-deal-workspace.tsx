"use client";

import { useEffect, useMemo, useState } from "react";
import Link from "next/link";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  getCreatorDealWorkspace, getCreatorDealWorkspaceMedia,
  type CreatorDealWorkspace, type CreatorDealWorkspaceMedia,
} from "@/lib/supabase/creator-deal-workspace";
import { DealDeliverablesPanel } from "@/components/deals/deal-deliverables-panel";

const typeLabels = { tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads" };

function stageLabel(stage: CreatorDealWorkspace["deal_stage"]): string {
  const labels: Record<CreatorDealWorkspace["deal_stage"], string> = {
    accepted_or_outreach: "Accepted",
    contract_pending: "Contract being prepared",
    signed_pre_start: "Signed · Before start",
    in_progress: "In progress",
    creator_marked_complete: "Awaiting Brand review",
    brand_dispute: "Completion under review",
    approved: "Approved",
    payment_due: "Payment due",
    payment_in_progress: "Payment in progress",
    completed: "Completed",
    read_only_archive: "Archived",
  };
  return labels[stage];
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

export function CreatorDealWorkspaceView({ dealId, userId, chatReady, roomReady, appearance = "system" }: {
  dealId: string; userId: string; chatReady: boolean; roomReady: boolean;
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [workspace, setWorkspace] = useState<CreatorDealWorkspace | null>(null);
  const [media, setMedia] = useState<CreatorDealWorkspaceMedia | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "missing" | "error">("loading");
  const [retry, setRetry] = useState(0);

  useEffect(() => {
    let active = true;
    setState("loading");
    setWorkspace(null);
    setMedia(null);
    getCreatorDealWorkspace(client, dealId).then(async (result) => {
      if (!active) return;
      if (!result) { setState("missing"); return; }
      setWorkspace(result);
      setState("ready");
      const signed = await getCreatorDealWorkspaceMedia(client, result);
      if (active) setMedia(signed);
    }, () => { if (active) setState("error"); });
    return () => { active = false; };
  }, [client, dealId, retry]);

  return <main className={`creator-workspace creator-workspace--${appearance}`}>
    <header className="creator-workspace__header">
      <Link href="/deals" aria-label="Back to my deals">←</Link>
      <span>Creator · My deals</span>
    </header>
    <div className="creator-workspace__body">
      {state === "loading" && <p className="creator-workspace__state" role="status">Loading this deal…</p>}
      {state === "error" && <div className="creator-workspace__state" role="alert">
        <p>This deal workspace could not load.</p>
        <button type="button" onClick={() => setRetry((current) => current + 1)}>Try again</button>
      </div>}
      {state === "missing" && <div className="creator-workspace__state" role="status">
        <p>This deal is unavailable for this account.</p><Link href="/deals">Back to my deals</Link>
      </div>}
      {state === "ready" && workspace && <>
        <div className="creator-workspace__identity">
          <span className="creator-workspace__avatar" aria-hidden="true">
            {media?.brandAvatarUrl ? <img src={media.brandAvatarUrl} alt="" />
              : workspace.brand_display_name.slice(0, 1).toUpperCase()}
          </span>
          <div>
            <p>{workspace.brand_display_name} <span>@{workspace.brand_handle}</span></p>
            <small>{typeLabels[workspace.campaign_type]}</small>
          </div>
        </div>
        <h1>{workspace.title || "Campaign workspace"}</h1>
        <p className="creator-workspace__stage">{stageLabel(workspace.deal_stage)}</p>
        <p className="creator-workspace__origin">
          {workspace.deal_origin === "brand_outreach" ? "Brand outreach" : "Accepted application"}
          {" · "}{new Date(workspace.accepted_at).toLocaleDateString()}
        </p>

        {(workspace.deal_stage === "accepted_or_outreach" || workspace.deal_stage === "contract_pending") &&
          <aside className="creator-workspace__notice">
            Work begins after the contract has been reviewed and signed.
          </aside>}

        <section className="creator-workspace__section" aria-labelledby="deal-brief-heading">
          <div className="creator-workspace__section-heading">
            <h2 id="deal-brief-heading">Campaign brief</h2>
            <span>Version {workspace.campaign_version}</span>
          </div>
          {workspace.brief && <p className="creator-workspace__text">{workspace.brief}</p>}
          {workspace.requirements && <div className="creator-workspace__field">
            <h3>Requirements</h3><p>{workspace.requirements}</p>
          </div>}
          {workspace.deliverables_summary && <div className="creator-workspace__field">
            <h3>Deliverables overview</h3><p>{workspace.deliverables_summary}</p>
          </div>}
          {workspace.deliverable_items.length > 0 && <div className="creator-workspace__field">
            <h3>Deliverable checklist</h3>
            <ol>{workspace.deliverable_items.map((item) => <li key={item.id}>
              <strong>{item.title}</strong>
              {item.instructions && <p>{item.instructions}</p>}
            </li>)}</ol>
          </div>}
          {workspace.rights_summary && <div className="creator-workspace__field">
            <h3>Usage and rights</h3><p>{workspace.rights_summary}</p>
          </div>}
          {workspace.account_requirements && <div className="creator-workspace__field">
            <h3>Account requirements</h3><p>{workspace.account_requirements}</p>
          </div>}
          {workspace.required_two_account_platforms.length > 0 && <div className="creator-workspace__field">
            <h3>Required verified accounts</h3>
            <p>Two accounts each on {workspace.required_two_account_platforms.map((platform) => ({
              tiktok: "TikTok", tiktok_shop: "TikTok Shop", instagram: "Instagram",
              facebook: "Facebook", youtube: "YouTube",
            })[platform]).join(", ")}.</p>
          </div>}
          {workspace.due_at && <div className="creator-workspace__field">
            <h3>Campaign due date</h3>
            <p>{new Date(workspace.due_at).toLocaleDateString(undefined,
              { year: "numeric", month: "long", day: "numeric" })}</p>
          </div>}
          {media?.shopImageUrls.map((url, index) => <ProductImage key={`${url}-${index}-${retry}`}
            url={url} index={index} onRetry={() => setRetry((current) => current + 1)} />)}
          {workspace.examples.length > 0 && <div className="creator-workspace__field">
            <h3>Examples</h3>
            <ul>{workspace.examples.map((example) => <li key={example.position}>
              {example.reference_url && <ExampleLink href={example.reference_url}
                label={`Open example ${example.position}`} />}
              {example.note && <p>{example.note}</p>}
            </li>)}</ul>
          </div>}
          {!workspace.brief && !workspace.requirements && !workspace.deliverables_summary &&
            workspace.deliverable_items.length === 0 &&
            !workspace.rights_summary && !workspace.account_requirements && !workspace.due_at &&
            workspace.examples.length === 0 && <p className="creator-workspace__muted">
              No campaign brief details are available.
            </p>}
        </section>

        <DealDeliverablesPanel dealId={workspace.deal_id} userId={userId} role="creator"
          appearance={appearance} />

        <section className="creator-workspace__section" aria-labelledby="deal-next-heading">
          <h2 id="deal-next-heading">Stay connected</h2>
          <div className="creator-workspace__links">
            {chatReady && <Link href={`/deals/${workspace.deal_id}/messages`}>Open conversation</Link>}
            {roomReady && <Link href={`/deals/${workspace.deal_id}/room`}>Open campaign room</Link>}
            {!chatReady && !roomReady && <p className="creator-workspace__muted">
              Conversation and campaign room links are not enabled in this preview.
            </p>}
          </div>
        </section>
      </>}
    </div>
  </main>;
}
