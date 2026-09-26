import Link from "next/link";
import { PublicPrimaryAction, SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "How it works | Cosign",
  "How Cosign is designed to bring creator and brand campaign work into one shared place.",
  "/how-it-works",
);

export default function HowItWorksPage() {
  return (
    <>
      <SiteHeader />
      <main id="main-content" tabIndex={-1}>
        <section className="page-hero page-hero--how" aria-labelledby="how-title">
          <div className="page-hero-inner">
            <p className="eyebrow">How it works</p>
            <h1 id="how-title">The work moves forward together.</h1>
            <p className="hero-lede">Cosign is in development. Its creator and brand experiences are being built around one shared campaign record, from discovery and agreement through delivery and payment status.</p>
            <div className="hero-actions">
              <PublicPrimaryAction fallbackHref="#paths" fallbackLabel="Choose your path" />
              <Link className="text-link" href="/creators">For creators</Link>
              <Link className="text-link" href="/brands">For brands</Link>
            </div>
          </div>
        </section>

        <section className="content-section" id="paths" aria-labelledby="paths-title">
          <p className="eyebrow">Two sides of the same work</p>
          <h2 id="paths-title">A clear path for each role.</h2>
          <div className="path-grid">
            <article className="path-panel">
              <p className="path-label">Creator path</p>
              <ol className="path-list">
                <li><strong>Discover</strong><span>Explore campaigns across TikTok Shop, UGC, and Meta Ads.</span></li>
                <li><strong>Connect</strong><span>Apply to a campaign or respond to brand outreach.</span></li>
                <li><strong>Agree</strong><span>Review the brief and formal deal terms for accepted work.</span></li>
                <li><strong>Deliver</strong><span>Submit links, receive feedback, and follow the recorded payment state.</span></li>
              </ol>
              <Link className="text-link" href="/creators">More for creators <span aria-hidden="true">↗</span></Link>
            </article>
            <article className="path-panel">
              <p className="path-label">Brand path</p>
              <ol className="path-list">
                <li><strong>Plan</strong><span>Set the campaign brief and the terms of the work.</span></li>
                <li><strong>Choose</strong><span>Review applicants or reach out to creators directly.</span></li>
                <li><strong>Work together</strong><span>Keep agreements, discussion, and deliverables connected.</span></li>
                <li><strong>Close out</strong><span>Review work, record feedback, and meet payment obligations.</span></li>
              </ol>
              <Link className="text-link" href="/brands">More for brands <span aria-hidden="true">↗</span></Link>
            </article>
          </div>
        </section>
      </main>
      <SiteFooter />
    </>
  );
}
