"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { roleNavigationDestinations, type RoleNavigationLabel, type RoleNavigationRole } from "@/lib/role-navigation";

type PageCopy = { title: string; description: string };
type Destination = RoleNavigationLabel;
type Workspace = RoleNavigationRole;

const pages: Record<Workspace, Partial<Record<Destination, PageCopy>>> = {
  creator: {
    Desk: { title: "Your work, in one place.", description: "A clear view of opportunities, active work, and what needs your attention." },
    Board: { title: "Find your next opportunity.", description: "Compare campaign briefs for TikTok Shop, UGC, and Meta Ads before you apply." },
    Community: { title: "Your creator community.", description: "Build trusted connections and choose what you share with each friend." },
    Deals: { title: "Your collaborations.", description: "Keep accepted work, deliverables, and campaign conversations connected." },
    Training: { title: "Learn at your own pace.", description: "Training will live here when the approved lessons are ready." },
    Office: { title: "Your Creator Office.", description: "Manage your profile and see verified progress in one place." },
  },
  brand: {
    Desk: { title: "Your brand workspace.", description: "Campaign activity, creator conversations, and next steps for your team." },
    Campaigns: { title: "Campaigns and reviews.", description: "Prepare briefs, publish them when ready, and review applications in context." },
    Creators: { title: "Discover creators.", description: "Explore published profiles and keep outreach connected to campaign work." },
    Contracts: { title: "Contracts, kept in context.", description: "Review draft terms alongside the campaign and deliverables they cover." },
    Inbox: { title: "Conversations with context.", description: "Keep messages with the campaign or collaboration they belong to." },
  },
};

export function ProductDemo() {
  const [workspace, setWorkspace] = useState<Workspace>("creator");
  const [destination, setDestination] = useState<Destination>("Desk");
  const titleRef = useRef<HTMLHeadingElement>(null);
  const focusRoute = `${workspace}:${destination}`;
  const previousFocusRoute = useRef(focusRoute);
  const creator = workspace === "creator";
  const destinations = roleNavigationDestinations[workspace];
  const copy = pages[workspace][destination] ?? pages[workspace].Desk!;

  function selectWorkspace(next: Workspace) {
    setWorkspace(next);
    setDestination("Desk");
  }

  useEffect(() => {
    if (previousFocusRoute.current === focusRoute) return;
    previousFocusRoute.current = focusRoute;
    titleRef.current?.focus({ preventScroll: true });
    window.scrollTo(0, 0);
  }, [focusRoute]);

  return <main className="product-demo" aria-labelledby="product-demo-title">
    <header className="product-demo__header">
      <Link className="product-demo__back" href="/auth?mode=signin" aria-label="Back to Cosign sign in">← <span>Sign in</span></Link>
      <Link className="product-demo__wordmark" href="/" aria-label="Cosign home">
        <img src="/cosign-wordmark.png" alt="Cosign" />
      </Link>
      <span className="product-demo__badge">DEMO</span>
    </header>

    <div className="product-demo__switch" role="group" aria-label="Choose workspace preview">
      {(["creator", "brand"] as const).map((option) => <button key={option}
        type="button" aria-pressed={workspace === option}
        onClick={() => selectWorkspace(option)}>
        {option === "creator" ? "Creator" : "Brand"}
      </button>)}
    </div>

    <section className="product-demo__content">
      <p className="product-demo__eyebrow">{creator ? "CREATOR WORKSPACE" : "BRAND WORKSPACE"}</p>
      <h1 id="product-demo-title" ref={titleRef} tabIndex={-1}>{copy.title}</h1>
      <p className="product-demo__lede">{copy.description}</p>

      <aside className="product-demo__notice">
        <span aria-hidden="true">◉</span>
        <p><strong>Preview only</strong><br />No account is signed in. Example content is labeled; nothing is saved or sent.</p>
      </aside>

      <div className={`product-demo__panels${destination === "Desk" ? " product-demo__panels--desk" : ""}`}>
        {destination === "Desk" && <>
          <OverviewCard creator={creator} />
          <section className="product-demo__desk-section" aria-labelledby="product-demo-workflow-title">
            <h2 id="product-demo-workflow-title" className="product-demo__section-title">{creator ? "Your next steps" : "Campaign workflow"}</h2>
            <SequenceCard rows={creator ? [
              ["Explore a brief", "Review the scope and requirements."],
              ["Apply and connect", "Keep your application attached to the campaign."],
              ["Work together", "Track deliverables and next steps in context."],
            ] : [
              ["Prepare a campaign", "Set the brief, deliverables, and terms."],
              ["Review applicants", "Keep decisions and creator details together."],
              ["Work together", "Follow messages and deliverables in context."],
            ]} />
          </section>
          <section className="product-demo__desk-section" aria-labelledby="product-demo-discovery-title">
            <h2 id="product-demo-discovery-title" className="product-demo__section-title">{creator ? "Explore the Board" : "Find creators"}</h2>
            <EntryCard creator={creator} onOpen={() => setDestination(creator ? "Board" : "Creators")} />
          </section>
        </>}

        {creator && destination === "Board" && <>
          <ExampleBriefCard />
          <InfoCard title="Know the scope before applying"
            body="Campaign type, deliverables, rights, timing, and compensation terms belong in the brief so you can decide with context." />
        </>}

        {creator && destination === "Community" && <>
          <FeatureCard eyebrow="FRIENDS & CIRCLES" title="Connections stay under your control"
            body="Choose who can see shared activity. Messaging and community features belong to your Creator workspace."
            items={["Profile and activity sharing start private.", "Provider metrics appear only after an approved connection is verified.", "No real people or activity are included in this preview."]} />
        </>}

        {creator && destination === "Deals" && <>
          <FeatureCard eyebrow="ACCEPTED WORK" title="Keep each collaboration organized"
            body="A real collaboration can bring its scope, deliverables, and campaign conversation together."
            items={["Review the agreed campaign scope.", "Submit a link for each deliverable.", "Keep feedback and next steps with the deal."]}
            note="This preview does not create a deal, sign a contract, or move money." />
        </>}

        {creator && destination === "Training" && <>
          <EmptyCard title="Lessons are not available yet"
            body="The Training destination is in the product navigation. Its lesson library will open when the approved curriculum is ready." />
        </>}

        {creator && destination === "Office" && <>
          <article className="product-demo__card product-demo__profile">
            <span className="product-demo__avatar" aria-hidden="true">C</span>
            <div><h2>Creator profile</h2><p>Experience, niches, work samples, and verified account status live here.</p></div>
          </article>
          <FeatureCard eyebrow="PROGRESS & ACCOUNT" title="Verified activity shapes your progress"
            body="Rank and credits come from recorded product activity. Payment and social totals appear only when their services provide verified data."
            note="No rank, balance, or performance figures are invented in this demo." />
          <DiscordSupportCard />
        </>}

        {!creator && destination === "Campaigns" && <>
          <FeatureCard eyebrow="CAMPAIGN WORKFLOW" title="From a reviewed brief to applicants"
            body="Campaign tools keep the published brief version and its application review connected."
            items={["Prepare and save a private draft.", "Publish when the brief is ready.", "Review applicants against the published terms."]}
            note="No campaign records or performance totals are shown in this preview." />
        </>}

        {!creator && destination === "Creators" && <>
          <FeatureCard eyebrow="CREATOR DISCOVERY" title="Find published Creator profiles"
            body="Review public profile details, then keep any outreach attached to the right campaign."
            tags={["Niche", "Platform", "Published profile"]}
            note="No sample people or unverified performance numbers are shown." />
        </>}

        {!creator && destination === "Contracts" && <>
          <FeatureCard eyebrow="DRAFT PREPARATION" title="Review terms before a contract is sent"
            body="A draft can organize the accepted campaign scope, payment schedule, and additional notes for review."
            items={["Terms stay attached to the campaign snapshot.", "Saved drafts can be reviewed and revised.", "Legal approval and signature evidence are not connected."]}
            note="This preview does not send or sign an agreement." />
        </>}

        {destination === "Inbox" && <>
          <EmptyCard title="Your inbox is ready when you are"
            body="Messages appear after a real campaign or collaboration connects people. No sample conversations are shown here." />
        </>}
        {destination === "Desk" && <DiscordSupportCard />}
      </div>
    </section>

    <nav className={`product-demo__tabs product-demo__tabs--${workspace}`} aria-label={`${creator ? "Creator" : "Brand"} preview navigation`}>
      {destinations.map((item) => <button key={item} type="button"
        aria-current={destination === item ? "page" : undefined}
        onClick={() => setDestination(item)}>
        <span aria-hidden="true">{tabSymbol(item)}</span>
        {item}
      </button>)}
    </nav>
  </main>;
}

function OverviewCard({ creator }: { creator: boolean }) {
  return <article className="product-demo__card product-demo__overview">
    <div className="product-demo__card-head">
      <p>{creator ? "Creator overview" : "Brand overview"}</p><span>PREVIEW</span>
    </div>
    <h2>{creator ? "Wallet and verified analytics" : "Campaign performance"}</h2>
    <p>{creator
      ? "Payment and social data appear only after their services are connected and verified."
      : "Performance totals appear only when approved providers supply verified data."}</p>
    <span className="product-demo__status">{creator ? "Not connected" : "No live data"}</span>
  </article>;
}

function SequenceCard({ rows }: { rows: [string, string][] }) {
  return <article className="product-demo__card product-demo__workflow">
    {rows.map(([title, detail], index) => <div className="product-demo__workflow-row" key={title}>
      <span>{index + 1}</span><div><strong>{title}</strong><p>{detail}</p></div>
    </div>)}
  </article>;
}

function EntryCard({ creator, onOpen }: { creator: boolean; onOpen: () => void }) {
  return <article className="product-demo__card product-demo__entry">
    <div className="product-demo__entry-heading">
      <span className="product-demo__entry-icon" aria-hidden="true">{creator ? "⌕" : "◎"}</span>
      <div><h2>{creator ? "Campaign Board" : "Creator discovery"}</h2>
        <p>{creator
          ? "See campaign types, deliverables, and requirements before applying."
          : "Find potential partners and keep outreach tied to your campaigns."}</p></div>
    </div>
    <div className="product-demo__chips">
      {(creator ? ["UGC", "TikTok Shop", "Meta Ads"] : ["Niche", "Platform", "Published profile"])
        .map((item) => <span key={item}>{item}</span>)}
    </div>
    <button className="product-demo__text-action" type="button" onClick={onOpen}>
      {creator ? "Preview the Board" : "Preview creator discovery"}<span aria-hidden="true">→</span>
    </button>
  </article>;
}

function ExampleBriefCard() {
  return <article className="product-demo__card product-demo__example">
    <div className="product-demo__card-head">
      <p>Example public brief</p><span>ILLUSTRATIVE</span>
    </div>
    <h2>Short-form product story</h2>
    <p>A sample card showing where a campaign’s category, deliverables, and application requirements appear.</p>
    <div className="product-demo__chips"><span>UGC</span><span>Example only</span></div>
    <p className="product-demo__example-note">Fictional preview content. This is not a live offer.</p>
  </article>;
}

function FeatureCard({ eyebrow, title, body, items = [], tags = [], note }: {
  eyebrow: string; title: string; body: string; items?: string[]; tags?: string[]; note?: string;
}) {
  return <article className="product-demo__card product-demo__feature">
    <div className="product-demo__card-head"><p>{eyebrow}</p><span>PREVIEW</span></div>
    <h2>{title}</h2><p>{body}</p>
    {tags.length > 0 && <div className="product-demo__chips">{tags.map((tag) => <span key={tag}>{tag}</span>)}</div>}
    {items.length > 0 && <ul className="product-demo__feature-list">
      {items.map((item) => <li key={item}>{item}</li>)}
    </ul>}
    {note && <p className="product-demo__feature-note">{note}</p>}
  </article>;
}

function InfoCard({ title, body }: { title: string; body: string }) {
  return <article className="product-demo__card product-demo__info">
    <span className="product-demo__info-icon" aria-hidden="true">✦</span>
    <div><h2>{title}</h2><p>{body}</p></div>
  </article>;
}

function EmptyCard({ title, body }: { title: string; body: string }) {
  return <article className="product-demo__card product-demo__empty">
    <span className="product-demo__info-icon" aria-hidden="true">✦</span>
    <h2>{title}</h2><p>{body}</p>
  </article>;
}

function DiscordSupportCard() {
  return <article className="product-demo__card product-demo__support">
    <div><h2>Need help?</h2>
      <p>Join Cosign on Discord for support. Keep passwords, payment details, and private campaign information out of public channels.</p></div>
    <a href="https://discord.gg/GXcPAjk84h" target="_blank" rel="noreferrer">Join Discord <span aria-hidden="true">↗</span></a>
  </article>;
}

function tabSymbol(destination: Destination) {
  const symbols: Record<Destination, string> = {
    Desk: "⌂", Board: "▤", Community: "♧", Deals: "◇", Training: "▱", Office: "▦",
    Campaigns: "▤", Creators: "◎", Contracts: "▧", Inbox: "◌",
  };
  return symbols[destination];
}
