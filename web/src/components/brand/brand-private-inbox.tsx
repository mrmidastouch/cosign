"use client";

import { useEffect, useMemo, useRef, useState } from "react";
import Link from "next/link";
import { NotificationEntryLink } from "@/components/notification-entry-link";
import { BrandNavIcon } from "@/components/brand/brand-campaigns";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  listBrandCampaignSummaries,
  type BrandCampaignCursor, type BrandCampaignSummary,
} from "@/lib/supabase/brand-campaign-summaries";
import {
  listBrandPrivateInbox,
  type BrandInboxCursor, type BrandPrivateInboxRow,
} from "@/lib/supabase/brand-private-inbox";
import type { CampaignType } from "@/lib/supabase/campaigns";

const kinds: { key: CampaignType; label: string }[] = [
  { key: "tiktok_shop", label: "TikTok Shop" },
  { key: "ugc", label: "UGC" },
  { key: "meta_ads", label: "Meta Ads" },
];

export function BrandPrivateInbox({ workspaceId, brandName, campaignReady = false,
  roomReady = false, notificationsReady = false }: {
  workspaceId: string; brandName: string; campaignReady?: boolean;
  roomReady?: boolean; notificationsReady?: boolean;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const [rows, setRows] = useState<BrandPrivateInboxRow[]>([]);
  const [cursor, setCursor] = useState<BrandInboxCursor | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error">("loading");
  const [retry, setRetry] = useState(0);
  const generation = useRef(0);
  const [rooms, setRooms] = useState<BrandCampaignSummary[]>([]);
  const [roomCursor, setRoomCursor] = useState<BrandCampaignCursor | null>(null);
  const [roomState, setRoomState] = useState<"loading" | "ready" | "error" | "more">(
    roomReady ? "loading" : "ready"
  );
  const [roomRetry, setRoomRetry] = useState(0);
  const roomGeneration = useRef(0);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    listBrandPrivateInbox(client, workspaceId).then((page) => {
      if (!active || current !== generation.current) return;
      setRows(page.conversations);
      setCursor(page.nextCursor);
      setState("ready");
    }, () => {
      if (active && current === generation.current) setState("error");
    });
    return () => { active = false; };
  }, [client, workspaceId, retry]);

  useEffect(() => {
    if (!roomReady) return;
    let active = true;
    const current = ++roomGeneration.current;
    listBrandCampaignSummaries(client, workspaceId).then((page) => {
      if (!active || current !== roomGeneration.current) return;
      setRooms(page.campaigns);
      setRoomCursor(page.nextCursor);
      setRoomState("ready");
    }, () => {
      if (active && current === roomGeneration.current) setRoomState("error");
    });
    return () => { active = false; };
  }, [client, workspaceId, roomReady, roomRetry]);

  async function loadMore() {
    if (!cursor || state === "more") return;
    const current = generation.current;
    setState("more");
    try {
      const page = await listBrandPrivateInbox(client, workspaceId, { before: cursor });
      if (current !== generation.current) return;
      setRows((previous) => {
        const seen = new Set(previous.map((row) => row.deal_id));
        return [...previous, ...page.conversations.filter((row) => !seen.has(row.deal_id))];
      });
      setCursor(page.nextCursor);
      setState("ready");
    } catch {
      if (current === generation.current) setState("more_error");
    }
  }

  async function loadMoreRooms() {
    if (!roomCursor || roomState === "more") return;
    const current = roomGeneration.current;
    setRoomState("more");
    try {
      const page = await listBrandCampaignSummaries(client, workspaceId, roomCursor);
      if (current !== roomGeneration.current) return;
      setRooms((previous) => {
        const seen = new Set(previous.map((room) => room.campaign_id));
        return [...previous, ...page.campaigns.filter((room) => !seen.has(room.campaign_id))];
      });
      setRoomCursor(page.nextCursor);
      setRoomState("ready");
    } catch {
      if (current === roomGeneration.current) setRoomState("error");
    }
  }

  return <div className="brand-campaigns brand-inbox">
    <header className="brand-campaigns__header">
      <img src="/cosign-wordmark.png" alt="Cosign" />
      <span>{brandName}</span>
    </header>
    <main className="brand-campaigns__main brand-inbox__main">
      <h1>Inbox</h1>
      {notificationsReady && <NotificationEntryLink role="brand"
        href={`/brand/notifications?workspace=${encodeURIComponent(workspaceId)}`} />}
      <p className="brand-campaigns__lede">Campaign rooms and private conversations for your deals.</p>
      {state === "loading" && <p className="brand-campaigns__message">Loading conversations…</p>}
      {state === "error" && <div className="brand-campaigns__message" role="alert">
        <p>Your conversations could not load.</p>
        <button type="button" onClick={() => {
          setState("loading");
          setRetry((value) => value + 1);
        }}>Try again</button>
      </div>}
      {roomReady && roomState === "loading" &&
        <p className="brand-campaigns__message">Loading campaign rooms…</p>}
      {roomReady && roomState === "error" && <div className="brand-campaigns__message" role="alert">
        <p>Campaign rooms could not load.</p>
        <button type="button" onClick={() => {
          setRoomState("loading");
          setRoomRetry((value) => value + 1);
        }}>Try again</button>
      </div>}
      {state === "ready" && rows.length === 0
        && (!roomReady || (rooms.length === 0 && roomState === "ready")) &&
        <p className="brand-campaigns__message">
          No conversations yet. Private conversations appear after an application is accepted or your team reaches out.
        </p>}
      {kinds.map(({ key, label }) => {
        const entries = rows.filter((row) => row.campaign_type === key);
        const kindRooms = roomReady ? rooms.filter((room) => room.campaign_type === key) : [];
        if (entries.length === 0 && kindRooms.length === 0) return null;
        const campaignIds = [...new Set([
          ...kindRooms.map((room) => room.campaign_id),
          ...entries.map((row) => row.campaign_id),
        ])];
        return <section className="brand-inbox__group" aria-label={label} key={key}>
          <h2>{label}</h2>
          {campaignIds.map((campaignId) => <div key={campaignId}
            className="brand-inbox__campaign">
            <h3>{kindRooms.find((room) => room.campaign_id === campaignId)?.title
              || entries.find((row) => row.campaign_id === campaignId)?.campaign_title
              || "Campaign"}</h3>
            <div className="brand-inbox__list">
              {roomReady && <Link className="brand-inbox__row brand-inbox__room"
                href={`/brand/inbox/room/${campaignId}?workspace=${encodeURIComponent(workspaceId)}`}>
                <span className={`brand-inbox__avatar brand-inbox__avatar--${key}`} aria-hidden="true">#</span>
                <span className="brand-inbox__body">
                  <span className="brand-inbox__context">Campaign room</span>
                  <strong>Announcements &amp; Main chat</strong>
                  <span className="brand-inbox__preview">Brief and shared campaign conversation</span>
                </span>
              </Link>}
              {entries
              .filter((row) => row.campaign_id === campaignId).map((row) =>
            <Link key={row.deal_id} className="brand-inbox__row"
              href={`/brand/inbox/${row.deal_id}?workspace=${encodeURIComponent(workspaceId)}`}>
              <span className={`brand-inbox__avatar brand-inbox__avatar--${key}`} aria-hidden="true">
                {row.creator_display_name.slice(0, 1).toUpperCase()}
              </span>
              <span className="brand-inbox__body">
                <span className="brand-inbox__context">
                  {row.campaign_title || "Campaign"} · {row.deal_origin === "brand_outreach"
                    ? "Outreach sent" : "Application accepted"}
                </span>
                <strong>{row.creator_display_name}</strong>
                <span className="brand-inbox__preview">
                  {row.last_message_preview
                    ? `${row.last_message_sender_role === "brand" ? "Brand: " : ""}${row.last_message_preview}`
                    : "Start your private conversation"}
                </span>
              </span>
              <time dateTime={row.activity_at}>
                {new Date(row.activity_at).toLocaleDateString()}
              </time>
            </Link>)}</div>
          </div>)}
        </section>;
      })}
      {cursor && <button type="button" className="brand-campaigns__more"
        disabled={state === "more"} onClick={() => void loadMore()}>
        {state === "more" ? "Loading more…" : state === "more_error"
          ? "Retry loading more" : "Load more"}
      </button>}
      {roomReady && roomCursor && roomState !== "error" &&
        <button type="button" className="brand-campaigns__more"
          disabled={roomState === "more"} onClick={() => void loadMoreRooms()}>
          {roomState === "more" ? "Loading rooms…" : "Load more campaign rooms"}
        </button>}
    </main>
    <nav className="brand-campaigns__nav" aria-label="Brand navigation">
      {["Desk", "Campaigns", "Creators", "Contracts", "Inbox"].map((name) =>
        name === "Campaigns" && campaignReady
          ? <Link key={name}
              href={`/brand/campaigns?workspace=${encodeURIComponent(workspaceId)}`}>
              <BrandNavIcon name={name} /><span>{name}</span>
            </Link>
          : <span key={name} className={name === "Inbox" ? "is-current" : "is-unavailable"}
              aria-current={name === "Inbox" ? "page" : undefined}>
              <BrandNavIcon name={name} /><span>{name}</span>
            </span>)}
    </nav>
  </div>;
}
