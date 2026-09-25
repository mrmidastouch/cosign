"use client";

import Link from "next/link";
import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { BrandNavIcon } from "./brand-campaigns";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  listDiscoverableCreators, signedCreatorPortraitUrl,
  type CreatorDiscoveryCursor, type DiscoverableCreator,
} from "@/lib/supabase/brand-creator-discovery";
import type { CampaignType } from "@/lib/supabase/campaigns";

type DiscoveryResult = {
  creators: DiscoverableCreator[];
  nextCursor: CreatorDiscoveryCursor | null;
  portraits: Record<string, string>;
};

type DiscoveryServices = {
  list: (before: CreatorDiscoveryCursor | null, search: string,
    kind: CampaignType | null) => Promise<DiscoveryResult>;
};

const categories: { key: CampaignType | null; label: string }[] = [
  { key: null, label: "All" },
  { key: "tiktok_shop", label: "TikTok Shop" },
  { key: "ugc", label: "UGC" },
  { key: "meta_ads", label: "Meta Ads" },
];

export function ConnectedBrandCreatorDiscovery({ workspaceId, brandName,
  campaignsReady = false, inboxReady = false }: {
  workspaceId: string;
  brandName: string;
  campaignsReady?: boolean;
  inboxReady?: boolean;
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
    };
  }, [workspaceId]);
  return <BrandCreatorDiscovery workspaceId={workspaceId} brandName={brandName}
    services={services} campaignsReady={campaignsReady} inboxReady={inboxReady} />;
}

export function BrandCreatorDiscovery({ workspaceId, brandName, services,
  campaignsReady = false, inboxReady = false }: {
  workspaceId: string;
  brandName: string;
  services: DiscoveryServices;
  campaignsReady?: boolean;
  inboxReady?: boolean;
}) {
  const [draftSearch, setDraftSearch] = useState("");
  const [search, setSearch] = useState("");
  const [kind, setKind] = useState<CampaignType | null>(null);
  const [creators, setCreators] = useState<DiscoverableCreator[]>([]);
  const [portraits, setPortraits] = useState<Record<string, string>>({});
  const [cursor, setCursor] = useState<CreatorDiscoveryCursor | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error">("loading");
  const [retry, setRetry] = useState(0);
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
