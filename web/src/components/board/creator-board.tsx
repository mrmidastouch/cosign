"use client";

import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { createAnonymousSupabaseClient } from "@/lib/supabase/public-profiles";
import {
  getPublicCampaignCardMedia,
  listPublicCampaignCards,
  type PublicCampaignCard,
  type PublicCampaignCardMedia,
  type PublicCampaignCursor,
  type PublicCampaignQuery,
} from "@/lib/supabase/public-campaign-cards";
import type { CampaignType } from "@/lib/supabase/campaigns";
import { campaignIntakeLabel, futureApplicationDeadline } from "@/lib/campaign-intake";

type CardWithMedia = PublicCampaignCard & PublicCampaignCardMedia;
type BoardPage = { cards: PublicCampaignCard[]; nextCursor: PublicCampaignCursor | null };
export type CreatorBoardServices = {
  list: (query: PublicCampaignQuery) => Promise<BoardPage>;
  media: (card: PublicCampaignCard) => Promise<PublicCampaignCardMedia>;
};

const categories: { label: string; kind?: CampaignType }[] = [
  { label: "All" },
  { label: "TikTok Shop", kind: "tiktok_shop" },
  { label: "UGC", kind: "ugc" },
  { label: "Meta Ads", kind: "meta_ads" },
];

const categoryLabel: Record<CampaignType, string> = {
  tiktok_shop: "TikTok Shop", ugc: "UGC", meta_ads: "Meta Ads",
};

const emptyMedia: PublicCampaignCardMedia = { brandAvatarUrl: null, shopImageUrl: null };

function money(minor: number | null, currency: string | null): string | null {
  if (minor === null || !currency || !Number.isSafeInteger(minor) || minor < 0) return null;
  try {
    const formatter = new Intl.NumberFormat(undefined, { style: "currency", currency });
    const digits = formatter.resolvedOptions().maximumFractionDigits ?? 2;
    return formatter.format(minor / (10 ** digits));
  } catch {
    return null;
  }
}

function paySummary(card: PublicCampaignCard): string {
  const flat = money(card.flat_pay_minor, card.currency_code);
  const parts = [
    flat ? `${flat} flat` : null,
    card.commission_terms?.trim() || null,
    card.product_terms?.trim() || null,
    card.reimbursement_terms?.trim() || null,
  ].filter((value): value is string => !!value);
  return parts.join(" · ") || "Compensation details in the brief";
}

export function CreatorNavIcon({ name }: { name: string }) {
  const paths: Record<string, React.ReactNode> = {
    Desk: <><path d="M3 10 12 3l9 7v10a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1z"/><path d="M9 21v-7h6v7"/></>,
    Board: <><rect x="3" y="4" width="18" height="16" rx="3"/><path d="M7 9h10M7 13h7M7 17h5"/></>,
    Community: <><circle cx="9" cy="8" r="3"/><path d="M3 20v-2a5 5 0 0 1 10 0v2M16 5a3 3 0 0 1 0 6M17 14a5 5 0 0 1 4 5v1"/></>,
    Deals: <><rect x="3" y="6" width="18" height="15" rx="2"/><path d="M8 6V4a1 1 0 0 1 1-1h6a1 1 0 0 1 1 1v2M3 12h18"/></>,
    Training: <><path d="m3 6 9-3 9 3-9 3zM5 9v9l7 3 7-3V9M12 9v12"/></>,
    Office: <><circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/></>,
  };
  return <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8"
    strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{paths[name]}</svg>;
}

function CampaignCard({ card }: { card: CardWithMedia }) {
  const deadline = futureApplicationDeadline(card.applications_close_at);
  return <article className="creator-board__card">
    <div className="creator-board__brand-row">
      <a className="creator-board__brand" href={`/profiles/${encodeURIComponent(card.brand_handle)}`}>
        <span className="creator-board__brand-avatar" aria-hidden="true">
          {card.brandAvatarUrl
            ? <img src={card.brandAvatarUrl} alt="" />
            : card.brand_display_name.slice(0, 1).toUpperCase()}
        </span>
        <span className="creator-board__brand-name">{card.brand_display_name}</span>
      </a>
      <span className={`creator-board__type creator-board__type--${card.campaign_type}`}>
        {categoryLabel[card.campaign_type]}
      </span>
    </div>
    {card.shopImageUrl && <img className="creator-board__product" src={card.shopImageUrl}
      alt={`${card.title || "Campaign"} product`} />}
    <h2><a className="creator-board__campaign-link"
      href={`/board/campaigns/${encodeURIComponent(card.campaign_id)}`}>
      {card.title || "Campaign"}
    </a></h2>
    <p className="creator-board__pay">{paySummary(card)}</p>
    {card.deliverables_summary && <p className="creator-board__summary">{card.deliverables_summary}</p>}
    <div className="creator-board__card-footer">
      <span>{campaignIntakeLabel(card.application_intake, card.applications_close_at)}</span>
      {deadline && <span>Closes {deadline.toLocaleDateString()}</span>}
    </div>
  </article>;
}

export function ConnectedCreatorBoard() {
  const services = useMemo<CreatorBoardServices>(() => {
    // An anonymous client keeps owner-readable drafts out of public discovery.
    const client = createAnonymousSupabaseClient();
    return {
      list: (query) => listPublicCampaignCards(client, query),
      media: (card) => getPublicCampaignCardMedia(client, card),
    };
  }, []);
  return <CreatorBoard services={services} />;
}

export function CreatorBoard({ services }: { services: CreatorBoardServices }) {
  const [draftSearch, setDraftSearch] = useState("");
  const [search, setSearch] = useState("");
  const [kind, setKind] = useState<CampaignType | undefined>();
  const [cards, setCards] = useState<CardWithMedia[]>([]);
  const [cursor, setCursor] = useState<PublicCampaignCursor | null>(null);
  const [state, setState] = useState<"loading" | "ready" | "error" | "more" | "more_error">("loading");
  const [retry, setRetry] = useState(0);
  const generation = useRef(0);

  useEffect(() => {
    let active = true;
    const current = ++generation.current;
    services.list({ kind, search, limit: 20 }).then(async (page) => {
      if (!active || current !== generation.current) return;
      setCards(page.cards.map((card) => ({ ...card, ...emptyMedia })));
      setCursor(page.nextCursor);
      setState("ready");
      const media = await Promise.all(page.cards.map((card) => services.media(card).catch(() => emptyMedia)));
      if (active && current === generation.current) {
        setCards(page.cards.map((card, index) => ({ ...card, ...media[index] })));
      }
    }, () => {
      if (active && current === generation.current) setState("error");
    });
    return () => { active = false; };
  }, [services, kind, search, retry]);

  async function loadMore() {
    if (!cursor || state === "more") return;
    const current = generation.current;
    setState("more");
    try {
      const page = await services.list({ kind, search, before: cursor, limit: 20 });
      if (current !== generation.current) return;
      const next = page.cards.map((card) => ({ ...card, ...emptyMedia }));
      setCards((previous) => [...previous, ...next]);
      setCursor(page.nextCursor);
      setState("ready");
      const media = await Promise.all(page.cards.map((card) => services.media(card).catch(() => emptyMedia)));
      if (current === generation.current) {
        setCards((previous) => previous.map((card) => {
          const index = page.cards.findIndex((newCard) => newCard.campaign_id === card.campaign_id);
          return index < 0 ? card : { ...card, ...media[index] };
        }));
      }
    } catch {
      if (current === generation.current) setState("more_error");
    }
  }

  function submitSearch(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const normalized = draftSearch.trim();
    if (normalized.length > 80) return;
    generation.current++;
    setCards([]);
    setCursor(null);
    setState("loading");
    setSearch(normalized);
    if (normalized === search) setRetry((value) => value + 1);
  }

  return <div className="creator-board">
    <header className="creator-board__header">
      <img src="/cosign-wordmark.png" alt="Cosign" />
      <span className="creator-board__header-label">Creator</span>
    </header>
    <main className="creator-board__main">
      <form className="creator-board__search" onSubmit={submitSearch} role="search">
        <label className="visually-hidden" htmlFor="board-search">Search campaigns or brands</label>
        <input id="board-search" type="search" maxLength={80} value={draftSearch}
          onChange={(event) => setDraftSearch(event.target.value)} placeholder="Search campaigns or brands" />
        <button type="submit" aria-label="Search campaigns"><span aria-hidden="true">⌕</span></button>
      </form>
      <h1>Browse campaigns</h1>
      <div className="creator-board__filters" role="group" aria-label="Campaign category">
        {categories.map((category) => <button key={category.label} type="button"
          className={kind === category.kind ? "is-selected" : ""}
          aria-pressed={kind === category.kind}
          onClick={() => {
            if (kind === category.kind) return;
            generation.current++;
            setCards([]); setCursor(null); setState("loading"); setKind(category.kind);
          }}>{category.label}</button>)}
      </div>
      <section className="creator-board__results" aria-label="Campaigns" aria-live="polite">
        {state === "loading" && <p className="creator-board__message">Loading campaigns…</p>}
        {state === "error" && <div className="creator-board__message" role="alert">
          <p>Campaigns could not load.</p><button onClick={() => { setState("loading"); setRetry((value) => value + 1); }}>Try again</button>
        </div>}
        {state !== "loading" && state !== "error" && cards.length === 0 && <div className="creator-board__message">
          <p>{search || kind ? "No published campaigns match these filters." : "No published campaigns yet."}</p>
        </div>}
        {cards.map((card) => <CampaignCard key={card.campaign_id} card={card} />)}
        {cursor && <button className="creator-board__more" type="button"
          disabled={state === "more"} onClick={loadMore}>
          {state === "more" ? "Loading more…" : state === "more_error" ? "Retry loading more" : "Load more"}
        </button>}
      </section>
    </main>
    <nav className="creator-board__nav" aria-label="Creator navigation">
      {["Desk", "Board", "Community", "Deals", "Training", "Office"].map((name) =>
        <span key={name} className={name === "Board" ? "is-current" : "is-unavailable"}
          aria-current={name === "Board" ? "page" : undefined}>
          <CreatorNavIcon name={name} /><span>{name}</span>
        </span>)}
    </nav>
  </div>;
}
