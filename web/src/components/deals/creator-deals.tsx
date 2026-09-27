"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { NotificationEntryLink } from "@/components/notification-entry-link";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  listCreatorDealPage, signDealBrandAvatar,
  type CreatorDealCard, type CreatorDealCursor, type CreatorDealStage,
} from "@/lib/supabase/creator-deals";

type DealWithAvatar = CreatorDealCard & { avatarUrl: string | null };
type LoadState = "loading" | "ready" | "error" | "more" | "more_error";

const kindLabel = {
  tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads",
};
const stageLabel: Record<CreatorDealStage, string> = {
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

export function CreatorDeals({ appearance = "system", chatReady = false, roomReady = false,
  notificationsReady = false, workspaceReady = false, deskReady = false,
  boardReady = false, communityReady = false }: {
  chatReady?: boolean; roomReady?: boolean; notificationsReady?: boolean;
  workspaceReady?: boolean; deskReady?: boolean; boardReady?: boolean;
  communityReady?: boolean; appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [deals, setDeals] = useState<DealWithAvatar[]>([]);
  const [cursor, setCursor] = useState<CreatorDealCursor | null>(null);
  const [state, setState] = useState<LoadState>("loading");
  const [retry, setRetry] = useState(0);
  const generation = useRef(0);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    setState("loading");
    listCreatorDealPage(client).then(async (page) => {
      if (!active || current !== generation.current) return;
      setDeals(page.deals.map((deal) => ({ ...deal, avatarUrl: null })));
      setCursor(page.nextCursor);
      setState("ready");
      const urls = await Promise.all(page.deals.map((deal) =>
        signDealBrandAvatar(client, deal).catch(() => null)));
      if (active && current === generation.current) {
        setDeals(page.deals.map((deal, index) => ({ ...deal, avatarUrl: urls[index] })));
      }
    }, () => {
      if (active && current === generation.current) setState("error");
    });
    return () => { active = false; };
  }, [client, retry]);

  async function loadMore() {
    if (!cursor || state === "more") return;
    const current = generation.current;
    setState("more");
    try {
      const page = await listCreatorDealPage(client, { before: cursor });
      if (current !== generation.current) return;
      const fresh = page.deals.filter((deal) =>
        !deals.some((existing) => existing.deal_id === deal.deal_id));
      setDeals((previous) => [...previous, ...fresh.map((deal) => ({ ...deal, avatarUrl: null }))]);
      setCursor(page.nextCursor);
      setState("ready");
      const urls = await Promise.all(fresh.map((deal) =>
        signDealBrandAvatar(client, deal).catch(() => null)));
      if (current === generation.current) {
        const byId = new Map(fresh.map((deal, index) => [deal.deal_id, urls[index]]));
        setDeals((previous) => previous.map((deal) => byId.has(deal.deal_id)
          ? { ...deal, avatarUrl: byId.get(deal.deal_id) ?? null } : deal));
      }
    } catch {
      if (current === generation.current) setState("more_error");
    }
  }

  return <div className={`role-desk role-desk--creator role-desk--${appearance} creator-board creator-deals`}>
    <header className="creator-board__header">
      <img src="/cosign-wordmark.png" alt="Cosign" />
      <span className="creator-board__header-label">Creator</span>
    </header>
    <main className="creator-board__main creator-deals__main">
      <h1>My deals</h1>
      {notificationsReady && <NotificationEntryLink role="creator"
        href="/notifications" />}
      <section className="creator-deals__results" aria-label="Deals" aria-live="polite">
        {state === "loading" && <p className="creator-board__message">Loading your deals…</p>}
        {state === "error" && <div className="creator-board__message" role="alert">
          <p>Your deals could not load.</p>
          <button type="button" onClick={() => setRetry((value) => value + 1)}>Try again</button>
        </div>}
        {state !== "loading" && state !== "error" && deals.length === 0 &&
          <div className="creator-deals__empty">
            <details><summary>Contracts</summary><p>No contracts to review yet.</p></details>
            <details><summary>Past deals</summary><p>No completed deals yet.</p></details>
            <div className="creator-deals__empty-copy">
              <h2>No campaigns yet</h2>
              <p>Accepted campaigns will appear here.</p>
            </div>
          </div>}
        {deals.map((deal) => <article key={deal.deal_id} className="creator-deals__card">
          <div className="creator-board__brand-row">
            <span className="creator-board__brand">
              <span className="creator-board__brand-avatar" aria-hidden="true">
                {deal.avatarUrl
                  ? <img src={deal.avatarUrl} alt="" />
                  : deal.brand_display_name.slice(0, 1).toUpperCase()}
              </span>
              <span className="creator-board__brand-name">{deal.brand_display_name}</span>
            </span>
            <span className={`creator-board__type creator-board__type--${deal.campaign_type}`}>
              {kindLabel[deal.campaign_type]}
            </span>
          </div>
          <h2>{deal.title || "Campaign"}</h2>
          <p className="creator-deals__stage">{deal.deal_origin === "brand_outreach"
            ? "Brand reached out" : stageLabel[deal.deal_stage]}</p>
          {deal.deal_stage === "contract_pending" &&
            <p className="creator-deals__note">Commercial terms are being prepared. No contract has been sent.</p>}
          {workspaceReady && <Link className="creator-deals__chat-link"
            href={`/deals/${deal.deal_id}`}>Continue work</Link>}
          {chatReady && <Link className="creator-deals__chat-link"
            href={`/deals/${deal.deal_id}/messages`}>Open conversation</Link>}
          {roomReady && <Link className="creator-deals__chat-link"
            href={`/deals/${deal.deal_id}/room`}>Open campaign room</Link>}
          <small>{deal.deal_origin === "brand_outreach" ? "Received" : "Accepted"}
            {" "}{new Date(deal.accepted_at).toLocaleDateString()}</small>
        </article>)}
        {cursor && <button type="button" className="creator-board__more"
          disabled={state === "more"} onClick={() => void loadMore()}>
          {state === "more" ? "Loading more…" : state === "more_error"
            ? "Retry loading more" : "Load more"}
        </button>}
      </section>
    </main>
    <DeskNavigation role="creator" current="Deals"
      ready={{ Desk: deskReady, Board: boardReady, Deals: true, Community: communityReady }}/>
  </div>;
}
