"use client";

import Link from "next/link";
import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { BrandNavIcon } from "./brand-campaigns";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  listDiscoverableCreators, signedCreatorPortraitUrl,
  type CreatorDiscoveryCursor, type DiscoverableCreator,
} from "@/lib/supabase/brand-creator-discovery";
import { CampaignOutreachSendSession, type CampaignOutreachAttempt } from "@/lib/campaign-outreach-send-session";
import { listBrandCampaignSummaries, type BrandCampaignSummary } from "@/lib/supabase/brand-campaign-summaries";
import { sendCampaignOutreachOffer } from "@/lib/supabase/campaign-outreach";
import type { CampaignType } from "@/lib/supabase/campaigns";

type DiscoveryResult = {
  creators: DiscoverableCreator[];
  nextCursor: CreatorDiscoveryCursor | null;
  portraits: Record<string, string>;
};

type DiscoveryServices = {
  list: (before: CreatorDiscoveryCursor | null, search: string,
    kind: CampaignType | null) => Promise<DiscoveryResult>;
  listCampaigns: () => Promise<BrandCampaignSummary[]>;
  sendOffer: (attempt: CampaignOutreachAttempt) => Promise<string>;
};

const categories: { key: CampaignType | null; label: string }[] = [
  { key: null, label: "All" },
  { key: "tiktok_shop", label: "TikTok Shop" },
  { key: "ugc", label: "UGC" },
  { key: "meta_ads", label: "Meta Ads" },
];

export function ConnectedBrandCreatorDiscovery({ workspaceId, brandName,
  campaignsReady = false, inboxReady = false, outreachReady = false }: {
  workspaceId: string;
  brandName: string;
  campaignsReady?: boolean;
  inboxReady?: boolean;
  outreachReady?: boolean;
}) {
  const services = useMemo<DiscoveryServices>(() => {
    const client = createBrowserSupabaseClient();
    return {
      list: async (before, search, kind) => {
        const page = await listDiscoverableCreators(client, workspaceId, {
          before, search, campaignType: kind,
        });
        const portraits: Record<string, string> = {};
        await Promise.all(page.creators.map(async (creator) => {
          const url = await signedCreatorPortraitUrl(client, creator).catch(() => null);
          if (url) portraits[creator.creator_profile_id] = url;
        }));
        return { ...page, portraits };
      },
      listCampaigns: async () => {
        const page = await listBrandCampaignSummaries(client, workspaceId, null, 50);
        return page.campaigns.filter((campaign) => campaign.visibility === "public"
          && campaign.campaign_state === "published" && campaign.published_version !== null);
      },
      sendOffer: (attempt) => sendCampaignOutreachOffer(client, attempt),
    };
  }, [workspaceId]);
  return <BrandCreatorDiscovery workspaceId={workspaceId} brandName={brandName}
    services={services} campaignsReady={campaignsReady} inboxReady={inboxReady}
    outreachReady={outreachReady} />;
}

export function BrandCreatorDiscovery({ workspaceId, brandName, services,
  campaignsReady = false, inboxReady = false, outreachReady = false }: {
  workspaceId: string;
  brandName: string;
  services: DiscoveryServices;
  campaignsReady?: boolean;
  inboxReady?: boolean;
  outreachReady?: boolean;
}) {
  const [draftSearch, setDraftSearch] = useState("");
  const [search, setSearch] = useState("");
  const [kind, setKind] = useState<CampaignType | null>(null);
  const [creators, setCreators] = useState<DiscoverableCreator[]>([]);
  const [portraits, setPortraits] = useState<Record<string, string>>({});
  const [cursor, setCursor] = useState<CreatorDiscoveryCursor | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error">("loading");
  const [retry, setRetry] = useState(0);
  const [outreachCreator, setOutreachCreator] = useState<DiscoverableCreator | null>(null);
  const generation = useRef(0);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    setState("loading");
    services.list(null, search, kind).then((page) => {
      if (!active || generation.current !== current) return;
      setCreators(page.creators);
      setPortraits(page.portraits);
      setCursor(page.nextCursor);
      setState("ready");
    }, () => {
      if (active && generation.current === current) setState("error");
    });
    return () => { active = false; };
  }, [services, search, kind, retry]);

  async function loadMore() {
    if (!cursor || state === "more") return;
    const current = generation.current;
    setState("more");
    try {
      const page = await services.list(cursor, search, kind);
      if (current !== generation.current) return;
      setCreators((previous) => {
        const seen = new Set(previous.map((creator) => creator.creator_profile_id));
        return [...previous, ...page.creators.filter((creator) =>
          !seen.has(creator.creator_profile_id))];
      });
      setPortraits((previous) => ({ ...previous, ...page.portraits }));
      setCursor(page.nextCursor);
      setState("ready");
    } catch {
      if (current === generation.current) setState("more_error");
    }
  }

  function submitSearch(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const query = draftSearch.trim();
    if (query === search) setRetry((value) => value + 1);
    else setSearch(query);
  }

  return <div className="brand-creators">
    <header className="brand-campaigns__header">
      <img src="/cosign-wordmark.png" alt="Cosign" />
      <span>{brandName}</span>
    </header>
    <main className="brand-creators__main">
      <h1>Creators</h1>
      <p className="brand-creators__lede">Explore published Creator profiles.</p>
      {outreachCreator && outreachReady && <BrandOutreachComposer
        key={outreachCreator.creator_profile_id}
        workspaceId={workspaceId} creator={outreachCreator}
        services={services} inboxReady={inboxReady}
        onClose={() => setOutreachCreator(null)} />}
      <form className="brand-creators__search" role="search" onSubmit={submitSearch}>
        <label htmlFor="brand-creator-search">Search Creators</label>
        <div>
          <input id="brand-creator-search" type="search" maxLength={80}
            value={draftSearch} onChange={(event) => setDraftSearch(event.target.value)}
            placeholder="Name, handle, or niche" />
          <button type="submit">Search</button>
        </div>
      </form>
      <div className="brand-creators__filters" aria-label="Campaign interests">
        {categories.map((category) => <button key={category.label} type="button"
          aria-pressed={kind === category.key}
          onClick={() => setKind(category.key)}>{category.label}</button>)}
      </div>
      {state === "loading" && <p className="brand-creators__message" role="status">
        Loading Creators…</p>}
      {state === "error" && <div className="brand-creators__message" role="alert">
        <p>Creators could not load.</p>
        <button type="button" onClick={() => setRetry((value) => value + 1)}>
          Try again
        </button>
      </div>}
      {state !== "loading" && state !== "error" && creators.length === 0 &&
        <p className="brand-creators__message">No published Creators match these filters.</p>}
      {state !== "loading" && state !== "error" && creators.length > 0 &&
        <ul className="brand-creators__list">{creators.map((creator) =>
          <li key={creator.creator_profile_id}>
            <div className="brand-creators__avatar" aria-hidden="true">
              {portraits[creator.creator_profile_id]
                ? <img src={portraits[creator.creator_profile_id]} alt="" />
                : creator.creator_display_name.slice(0, 1).toUpperCase()}
            </div>
            <div className="brand-creators__identity">
              <strong>{creator.creator_display_name}</strong>
              <span>@{creator.creator_handle}</span>
              <small>{creator.creator_niches.slice(0, 3).join(" · ")
                || creator.creator_experience}</small>
            </div>
            <Link href={`/profiles/${encodeURIComponent(creator.creator_handle)}`}>
              View<span className="visually-hidden"> {creator.creator_display_name}</span>
            </Link>
            {outreachReady && <button type="button"
              onClick={() => setOutreachCreator(creator)}>
              Reach out<span className="visually-hidden"> to {creator.creator_display_name}</span>
            </button>}
          </li>)}</ul>}
      {cursor && state !== "loading" && state !== "error" &&
        <button className="brand-creators__more" type="button"
          disabled={state === "more"} onClick={() => void loadMore()}>
          {state === "more" ? "Loading more…" : state === "more_error"
            ? "Retry loading more" : "Load more"}
        </button>}
    </main>
    <nav className="brand-campaigns__nav" aria-label="Brand navigation">
      {["Desk", "Campaigns", "Creators", "Contracts", "Inbox"].map((name) =>
        name === "Campaigns" && campaignsReady
          ? <Link key={name} href={`/brand/campaigns?workspace=${encodeURIComponent(workspaceId)}`}>
              <BrandNavIcon name={name}/><span>{name}</span>
            </Link>
          : name === "Inbox" && inboxReady
          ? <Link key={name} href={`/brand/inbox?workspace=${encodeURIComponent(workspaceId)}`}>
              <BrandNavIcon name={name}/><span>{name}</span>
            </Link>
          : <span key={name} className={name === "Creators" ? "is-current" : "is-unavailable"}
              aria-current={name === "Creators" ? "page" : undefined}>
              <BrandNavIcon name={name}/><span>{name}</span>
            </span>)}
    </nav>
  </div>;
}

function outreachError(cause: unknown, uncertain: boolean): string {
  const code = typeof cause === "object" && cause !== null && "code" in cause
    ? cause.code : null;
  if (code === "55000") return "This campaign is no longer available for outreach.";
  if (code === "42501" || code === "28000") {
    return "The Brand workspace or Creator is no longer available.";
  }
  if (code === "22023") return "Write an initial message of 1–4000 characters.";
  if (code === "23505") return "This outreach conflicts with a previous request. Reload and check the conversation.";
  return uncertain
    ? "The result is uncertain. Retry this same outreach to confirm it."
    : "The outreach could not be sent.";
}

function BrandOutreachComposer({ workspaceId, creator, services, inboxReady,
  onClose }: {
  workspaceId: string;
  creator: DiscoverableCreator;
  services: DiscoveryServices;
  inboxReady: boolean;
  onClose: () => void;
}) {
  const [campaigns, setCampaigns] = useState<BrandCampaignSummary[]>([]);
  const [campaignState, setCampaignState] = useState<"loading" | "ready" | "error">("loading");
  const [campaignId, setCampaignId] = useState("");
  const [message, setMessage] = useState("");
  const [pending, setPending] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [dealId, setDealId] = useState("");
  const campaign = campaigns.find((candidate) => candidate.campaign_id === campaignId);
  const storageKey = `cosign:campaign-outreach:${workspaceId}:${creator.creator_profile_id}`;
  const session = useMemo(() => new CampaignOutreachSendSession(
    services.sendOffer,
    () => crypto.randomUUID(),
    (attempt) => {
      if (attempt) window.sessionStorage.setItem(storageKey, JSON.stringify(attempt));
      else window.sessionStorage.removeItem(storageKey);
    },
  ), [services, storageKey]);

  useEffect(() => {
    let active = true;
    services.listCampaigns().then((rows) => {
      if (!active) return;
      setCampaigns(rows);
      setCampaignId((current) => current || rows[0]?.campaign_id || "");
      setCampaignState("ready");
    }, () => { if (active) setCampaignState("error"); });
    return () => { active = false; };
  }, [services]);

  useEffect(() => {
    setPending(false);
    setMessage("");
    setDealId("");
    setError("");
    try {
      const saved = window.sessionStorage.getItem(storageKey);
      if (!saved) return;
      const attempt = JSON.parse(saved) as CampaignOutreachAttempt;
      session.restorePending(attempt);
      setCampaignId(attempt.campaignId);
      setMessage(attempt.message);
      setPending(true);
      setError("An unconfirmed outreach is ready to retry with its original request ID.");
    } catch {
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Storage is optional. */ }
    }
  }, [session, storageKey]);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const pendingAttempt = session.pendingAttempt;
    if (busy || (!pendingAttempt && (!campaign?.published_version || !campaignId))) return;
    setBusy(true);
    setError("");
    try {
      let sentDeal: string;
      if (session.pendingAttempt) {
        sentDeal = await session.retryPending();
      } else {
        const selected = campaigns.find((item) => item.campaign_id === campaignId);
        if (!selected?.published_version) throw new Error("Select a published campaign.");
        sentDeal = await session.sendNew({
          workspaceId, campaignId, expectedVersion: selected.published_version,
          creatorProfileId: creator.creator_profile_id, message,
        });
      }
      setPending(false);
      setMessage("");
      setDealId(sentDeal);
    } catch (cause) {
      const uncertain = session.pendingAttempt !== null;
      setPending(uncertain);
      setError(outreachError(cause, uncertain));
    } finally { setBusy(false); }
  }

  return <section className="brand-outreach" aria-labelledby="brand-outreach-title">
    <div className="brand-outreach__heading">
      <div><h2 id="brand-outreach-title">Reach out to {creator.creator_display_name}</h2>
        <p>Send a private note with a published public campaign invitation. No contract is sent.</p></div>
      <button type="button" onClick={onClose} aria-label="Close outreach">Close</button>
    </div>
    {campaignState === "loading" && <p role="status">Loading published campaigns…</p>}
    {campaignState === "error" && <p role="alert">Campaigns could not load. Close this panel and try again.</p>}
    {campaignState === "ready" && !campaigns.length && !pending &&
      <p>No published public campaigns are available for outreach.</p>}
    {campaignState === "ready" && (campaigns.length > 0 || pending) && !dealId && <form onSubmit={submit}>
      <label htmlFor="outreach-campaign">Campaign</label>
      <select id="outreach-campaign" value={campaignId}
        disabled={pending || busy} onChange={(event) => setCampaignId(event.target.value)}>
        {pending && session.pendingAttempt
          && !campaigns.some((item) => item.campaign_id === session.pendingAttempt?.campaignId)
          && <option value={session.pendingAttempt.campaignId}>Original campaign</option>}
        {campaigns.map((item) => <option key={item.campaign_id} value={item.campaign_id}>
          {item.title || item.latest_draft_title || "Published campaign"}
        </option>)}
      </select>
      <label htmlFor="outreach-message">Private message</label>
      <textarea id="outreach-message" value={message} maxLength={4000} required
        disabled={pending || busy} onChange={(event) => setMessage(event.target.value)}
        placeholder="Introduce your invitation and what you'd like to discuss." />
      <div className="brand-outreach__actions">
        <span>{Array.from(message).length}/4000</span>
        <button type="submit" disabled={busy || !message.trim()}>
          {busy ? "Sending…" : pending ? "Retry same outreach" : "Send outreach"}
        </button>
      </div>
      {error && <p role="alert">{error}</p>}
    </form>}
    {dealId && <div role="status">
      <p>Outreach sent. The invitation and your message are in a private deal conversation. No contract has been sent.</p>
      {inboxReady && <Link href={`/brand/inbox/${dealId}?workspace=${encodeURIComponent(workspaceId)}`}>
        Open conversation
      </Link>}
    </div>}
  </section>;
}
