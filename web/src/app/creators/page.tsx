import Link from "next/link";
import { PublicPrimaryAction, SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "For creators | Cosign",
  "A closer look at the creator experience Cosign is building for TikTok Shop, UGC, and Meta Ads work.",
  "/creators",
);

const work = [
  { kind: "shop", title: "TikTok Shop", description: "Product-led collaborations with the Shop-specific brief, account, and content context close at hand." },
  { kind: "ugc", title: "UGC", description: "Creator-made work shaped by a brief, delivery terms, and a clear review path." },
  { kind: "meta", title: "Meta Ads", description: "Ad creative submitted for brand review before it is used in a campaign." },
];

export default function CreatorsPage() {
  return (
    <>
      <SiteHeader />
      <main id="main-content" tabIndex={-1}>
        <section className="page-hero" aria-labelledby="creators-title">
          <div className="page-hero-inner">
            <p className="eyebrow">For creators</p>
            <h1 id="creators-title">Find the work. Keep the work together.</h1>
            <p className="hero-lede">Cosign is being built for creator partnerships where the brief, conversations, agreed terms, delivery links, and payment status belong in one place.</p>
            <div className="hero-actions">
              <PublicPrimaryAction fallbackHref="/how-it-works" fallbackLabel="Explore the creator path" />
              <Link className="text-link" href="/how-it-works">How it works</Link>
            </div>
          </div>
        </section>

        <section className="content-section" aria-labelledby="creator-work-title">
          <p className="eyebrow">Three distinct ways to work</p>
          <h2 id="creator-work-title">Built around the kind of campaign.</h2>
          <div className="category-grid">
            {work.map(({ kind, title, description }) => (
              <article className={`category-card category-card--${kind}`} key={kind}>
                <span className="category-mark" aria-hidden="true" />
                <h3>{title}</h3>
                <p>{description}</p>
              </article>
            ))}
          </div>
        </section>

        <section className="flow-section" aria-labelledby="creator-flow-title">
          <div className="content-section flow-inner">
            <div>
              <p className="eyebrow">A clearer path through the work</p>
              <h2 id="creator-flow-title">From discovery to delivery.</h2>
              <p className="section-lede">The creator experience is designed to show what needs attention next without turning every application into a deal.</p>
            </div>
            <ol className="flow-list">
              <li><strong>Explore Board.</strong><span>Find campaigns that fit the work you want to make.</span></li>
              <li><strong>Apply with context.</strong><span>Share the right profile and account information for that campaign.</span></li>
              <li><strong>Work in Deals.</strong><span>Accepted work brings its brief, formal terms, conversations, and deliverables together.</span></li>
              <li><strong>Follow the work.</strong><span>See recorded feedback and payment status as work progresses.</span></li>
            </ol>
          </div>
        </section>
      </main>
      <SiteFooter />
    </>
  );
}
