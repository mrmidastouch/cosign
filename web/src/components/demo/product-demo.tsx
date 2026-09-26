"use client";

import Link from "next/link";
import { useState } from "react";

type Workspace = "creator" | "brand";
type Destination = "home" | "explore" | "work" | "inbox" | "profile";

const destinations: Destination[] = ["home", "explore", "work", "inbox", "profile"];

const labels: Record<Destination, string> = {
  home: "Home",
  explore: "Explore",
  work: "Work",
  inbox: "Inbox",
  profile: "Profile",
};

export function ProductDemo() {
  const [workspace, setWorkspace] = useState<Workspace>("creator");
  const [destination, setDestination] = useState<Destination>("home");
  const creator = workspace === "creator";

  const title = destination === "home"
    ? creator ? "Your work, in one place." : "Your brand workspace."
    : destination === "explore"
      ? creator ? "Find your next opportunity." : "Discover creators."
      : destination === "work"
        ? creator ? "Your collaborations." : "Campaigns and reviews."
        : destination === "inbox"
          ? "Conversations with context."
          : "Your Cosign profile.";

  const description = destination === "home"
    ? creator
      ? "A clear view of opportunities, active work, and what needs your attention."
      : "Campaign activity, creator conversations, and next steps for your team."
    : destination === "explore"
      ? creator
        ? "Browse briefs for TikTok Shop, UGC, and Meta Ads collaborations."
        : "Review creator profiles and organize campaign outreach."
      : destination === "work"
        ? creator
          ? "Applications, accepted work, deliverables, and agreements stay connected."
          : "Manage campaign drafts, published briefs, and applicant reviews."
        : destination === "inbox"
          ? "Keep messages with the campaign or collaboration they belong to."
          : creator
            ? "Show brands your experience, creative focus, and verified accounts."
            : "Share your company details and the partnerships you want to build.";

  function selectWorkspace(next: Workspace) {
    setWorkspace(next);
    setDestination("home");
  }

  return <main className="product-demo" aria-labelledby="product-demo-title">
    <header className="product-demo__header">
      <Link className="product-demo__back" href="/auth" aria-label="Back to Cosign sign in">← <span>Sign in</span></Link>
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

    <section className="product-demo__content" aria-live="polite">
      <p className="product-demo__eyebrow">{creator ? "CREATOR WORKSPACE" : "BRAND WORKSPACE"}</p>
      <h1 id="product-demo-title">{title}</h1>
      <p className="product-demo__lede">{description}</p>

      <aside className="product-demo__notice">
        <span aria-hidden="true">◉</span>
        <p><strong>Preview only</strong><br />No account is signed in. Nothing here is saved or sent.</p>
      </aside>

      <div className="product-demo__panels">
        {destination === "home" && <>
          <article className="product-demo__card product-demo__overview">
            <div className="product-demo__card-head">
              <p>{creator ? "Creator overview" : "Brand overview"}</p>
              <span>DEMO</span>
            </div>
            <h2>{creator ? "Wallet and verified analytics" : "Campaign performance"}</h2>
            <p>{creator
              ? "Payment and social data appear only after their services are connected and verified."
              : "Performance totals appear only when approved providers supply verified data."}</p>
            <span className="product-demo__status">{creator ? "Not connected" : "No live data"}</span>
          </article>
          <h2 className="product-demo__section-title">{creator ? "Next steps" : "Campaign workflow"}</h2>
          <WorkflowCard creator={creator} />
          <h2 className="product-demo__section-title">{creator ? "Opportunities" : "Creator discovery"}</h2>
          <EntryCard creator={creator} onOpen={() => setDestination(creator ? "explore" : "work")} />
        </>}

        {destination === "explore" && <>
          <EntryCard creator={creator} onOpen={() => setDestination("work")} />
          <InfoCard title={creator ? "Choose work that fits" : "Keep each brief organized"}
            body={creator
              ? "Campaign type, deliverables, and terms stay visible before you apply."
              : "Brief requirements and review status stay with the campaign."} />
        </>}

        {destination === "work" && <>
          <WorkflowCard creator={creator} />
          <InfoCard title="Private to your collaboration"
            body="Deal details and campaign conversations are scoped to the people working together." />
        </>}

        {destination === "inbox" && <EmptyCard title="Your inbox is ready when you are"
          body="Messages appear after you start or join a real campaign. No sample conversations are shown here." />}

        {destination === "profile" && <>
          <article className="product-demo__card product-demo__profile">
            <span className="product-demo__avatar" aria-hidden="true">{creator ? "C" : "B"}</span>
            <div>
              <h2>{creator ? "Creator profile" : "Brand profile"}</h2>
              <p>Your profile details will appear here after setup.</p>
            </div>
          </article>
          <InfoCard title="Verified details stay clear"
            body="Cosign distinguishes information you enter from connections confirmed by a provider." />
          <article className="product-demo__card product-demo__support">
            <div><h2>Need help?</h2>
              <p>Join Cosign on Discord for support. Keep passwords, payment details, and private campaign information out of public channels.</p></div>
            <a href="https://discord.gg/GXcPAjk84h" target="_blank" rel="noreferrer">Join Discord <span aria-hidden="true">↗</span></a>
          </article>
        </>}
      </div>
    </section>

    <nav className="product-demo__tabs" aria-label={`${creator ? "Creator" : "Brand"} preview navigation`}>
      {destinations.map((item) => {
        const label = !creator && item === "explore" ? "Creators"
          : !creator && item === "work" ? "Campaigns" : labels[item];
        return <button key={item} type="button" aria-current={destination === item ? "page" : undefined}
          onClick={() => setDestination(item)}>
          <span aria-hidden="true">{tabSymbol(item)}</span>
          {label}
        </button>;
      })}
    </nav>
  </main>;
}

function WorkflowCard({ creator }: { creator: boolean }) {
  const rows = creator
    ? ["Explore a brief", "Apply and connect", "Work together"]
    : ["Prepare a campaign", "Review applicants", "Work together"];
  const detail = ["Review the scope and requirements.", "Keep decisions and context together.", "Track messages, deliverables, and next steps."];
  return <article className="product-demo__card product-demo__workflow">
    {rows.map((row, index) => <div className="product-demo__workflow-row" key={row}>
      <span>{index + 1}</span><div><strong>{row}</strong><p>{detail[index]}</p></div>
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
      {(creator ? ["UGC", "TikTok Shop", "Meta Ads"] : ["Briefs", "Applicants", "Outreach"])
        .map((item) => <span key={item}>{item}</span>)}
    </div>
    <button className="product-demo__text-action" type="button" onClick={onOpen}>
      {creator ? "See how discovery works" : "See campaign tools"}<span aria-hidden="true">→</span>
    </button>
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

function tabSymbol(destination: Destination) {
  switch (destination) {
    case "home": return "⌂";
    case "explore": return "✦";
    case "work": return "▤";
    case "inbox": return "◌";
    case "profile": return "◎";
  }
}
