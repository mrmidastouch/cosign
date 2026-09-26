import Image from "next/image";
import Link from "next/link";
import { PublicPrimaryAction, SiteFooter, SiteHeader } from "@/components/public-shell";

const workTypes = [
  { name: "TikTok Shop", detail: "Shop campaigns and creator partnerships" },
  { name: "UGC", detail: "Creative work with a clear brief and delivery path" },
  { name: "Meta Ads", detail: "Creator-led ad creative and campaign work" },
];

export default function Home() {
  return (
    <>
      <SiteHeader />
      <main id="main-content" tabIndex={-1}>
        <section className="hero" aria-labelledby="hero-title">
          <div className="hero-copy">
            <p className="eyebrow">For creators and brands</p>
            <h1 id="hero-title">Good work deserves a better home.</h1>
            <p className="hero-lede">
              Cosign is being built to bring campaign work, conversations, contracts, deliverables, and progress into one shared place.
            </p>
            <div className="hero-actions">
              <PublicPrimaryAction fallbackHref="/how-it-works" fallbackLabel="See how it works" />
              <Link className="text-link" href="/creators">For creators</Link>
              <Link className="text-link" href="/brands">For brands</Link>
            </div>
          </div>
          <div className="hero-mark" aria-hidden="true">
            <Image src="/cosign-icon.png" alt="" width={1024} height={1024} />
          </div>
        </section>

        <section className="work-section" id="work" aria-labelledby="work-title">
          <p className="eyebrow">Three ways to create</p>
          <h2 id="work-title">Built around the work itself.</h2>
          <div className="work-grid">
            {workTypes.map((type) => (
              <article className="work-card" key={type.name}>
                <h3>{type.name}</h3>
                <p>{type.detail}</p>
              </article>
            ))}
          </div>
        </section>
      </main>
      <SiteFooter />
    </>
  );
}
