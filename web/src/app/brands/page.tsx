import Link from "next/link";
import { PublicPrimaryAction, SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "For brands | Cosign",
  "A closer look at the brand workspace Cosign is building for creator campaigns.",
  "/brands",
);

export default function BrandsPage() {
  return (
    <>
      <SiteHeader />
      <main id="main-content" tabIndex={-1}>
        <section className="page-hero page-hero--brand" aria-labelledby="brands-title">
          <div className="page-hero-inner">
            <p className="eyebrow">For brands</p>
            <h1 id="brands-title">Every creator partnership needs a clear place to work.</h1>
            <p className="hero-lede">Cosign is being built to keep campaign briefs, applicants, outreach, contracts, delivery links, feedback, and payment obligations connected to the same work.</p>
            <div className="hero-actions">
              <PublicPrimaryAction fallbackHref="/how-it-works" fallbackLabel="Explore the brand path" />
              <Link className="text-link" href="/how-it-works">How it works</Link>
            </div>
          </div>
        </section>

        <section className="content-section" aria-labelledby="brand-work-title">
          <p className="eyebrow">Built for campaign work</p>
          <h2 id="brand-work-title">One workspace. Distinct campaign needs.</h2>
          <p className="section-lede">TikTok Shop, UGC, and Meta Ads share a place to collaborate, while each keeps the brief and delivery details that make it different.</p>
          <div className="category-grid">
            <article className="category-card category-card--shop"><span className="category-mark" aria-hidden="true" /><h3>TikTok Shop</h3><p>Product and Shop account context stays with the campaign.</p></article>
            <article className="category-card category-card--ugc"><span className="category-mark" aria-hidden="true" /><h3>UGC</h3><p>Creative requirements and delivery terms remain easy to review.</p></article>
            <article className="category-card category-card--meta"><span className="category-mark" aria-hidden="true" /><h3>Meta Ads</h3><p>Ad creative moves through review before brand use.</p></article>
          </div>
        </section>

        <section className="flow-section" aria-labelledby="brand-flow-title">
          <div className="content-section flow-inner">
            <div>
              <p className="eyebrow">A shared record of the work</p>
              <h2 id="brand-flow-title">A better handoff at every stage.</h2>
              <p className="section-lede">The brand workspace is planned around clear decisions and visible next steps for the team.</p>
            </div>
            <ol className="flow-list">
              <li><strong>Set the campaign.</strong><span>Describe the work, requirements, and terms creators need to understand.</span></li>
              <li><strong>Find collaborators.</strong><span>Review applicants and reach out to creators in a campaign context.</span></li>
              <li><strong>Agree on terms.</strong><span>Keep the formal contract aligned with the work before delivery begins.</span></li>
              <li><strong>Review and close out.</strong><span>Give feedback during the campaign and keep delivery and payment history together.</span></li>
            </ol>
          </div>
        </section>
      </main>
      <SiteFooter />
    </>
  );
}
