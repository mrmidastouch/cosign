import Link from "next/link";
import { DeskNavigation } from "@/components/desks/desk-navigation";

const plannedTracks = [
  {
    icon: "sparkles",
    title: "Getting started",
    description: "A clear introduction to the Cosign creator experience.",
  },
  {
    icon: "layers",
    title: "Campaign work",
    description: "How campaign briefs, deliverables, and collaboration fit together.",
  },
  {
    icon: "chart",
    title: "Growing your practice",
    description: "Build steady habits as you take on new creator work.",
  },
] as const;

function TrackIcon({ name }: { name: (typeof plannedTracks)[number]["icon"] }) {
  if (name === "sparkles") return <><path d="m12 3 1.9 5.8L20 11l-6.1 2.1L12 19l-1.9-5.9L4 11l6.1-2.2L12 3Z"/><path d="m19 15 .9 2.1L22 18l-2.1.9L19 21l-.9-2.1L16 18l2.1-.9L19 15Z"/></>;
  if (name === "layers") return <><path d="m12 3 9 5-9 5-9-5 9-5Z"/><path d="m3 12 9 5 9-5M3 16l9 5 9-5"/></>;
  return <><path d="M4 19V5M4 19h17"/><path d="m7 15 4-4 3 2 6-7"/><path d="M16 6h4v4"/></>;
}

export function CreatorTrainingLocked({ appearance, ready }: {
  appearance: "light" | "dark" | "system";
  ready: Record<string, boolean>;
}) {
  return <div className={`role-desk role-desk--creator role-desk--${appearance} creator-training-shell creator-training-shell--${appearance}`}>
    <a className="skip-link" href="#main-content">Skip to main content</a>
    <header className="creator-training-header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark.png" alt="Cosign"/></Link>
      <span>Creator</span>
    </header>
    <main className="creator-training" id="main-content" tabIndex={-1}>
      <div className="creator-training__title-row">
        <div><p className="role-desk__eyebrow">Creator learning</p><h1>Training</h1></div>
        <span className="creator-training__status"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="5" y="10" width="14" height="11" rx="2"/><path d="M8 10V7a4 4 0 1 1 8 0v3"/></svg>Coming soon</span>
      </div>
      <section className="creator-training__hero" aria-labelledby="creator-training-heading">
        <div className="creator-training__hero-copy">
          <p className="creator-training__hero-kicker">Made for creators</p>
          <h2 id="creator-training-heading">Learn the craft. Build what’s next.</h2>
          <p>We’re preparing practical learning for the work you do with Cosign. These tracks are planned, but lessons aren’t open yet.</p>
        </div>
        <div className="creator-training__orb" aria-hidden="true"><span/><i/></div>
      </section>
      <section className="creator-training__tracks" aria-labelledby="creator-training-tracks">
        <div className="creator-training__section-heading"><div><p className="role-desk__eyebrow">A thoughtful place to begin</p><h2 id="creator-training-tracks">Three useful tracks</h2></div><span>In the works</span></div>
        <ul>{plannedTracks.map((track) => <li key={track.title}>
          <span className="creator-training__track-icon" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round"><TrackIcon name={track.icon}/></svg></span>
          <span className="creator-training__track-copy"><strong>{track.title}</strong><span>{track.description}</span></span>
          <span className="creator-training__track-lock" aria-label="Locked, coming soon"><svg viewBox="0 0 24 24" aria-hidden="true"><rect x="5" y="10" width="14" height="11" rx="2"/><path d="M8 10V7a4 4 0 1 1 8 0v3"/></svg><span>Soon</span></span>
        </li>)}</ul>
      </section>
      <p className="creator-training__note">No lessons are available yet. We’ll open Training when the curriculum is ready.</p>
    </main>
    <DeskNavigation role="creator" current="Training" ready={ready}/>
  </div>;
}
