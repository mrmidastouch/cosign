import Image from "next/image";

const workTypes = [
  { name: "TikTok Shop", detail: "Shop campaigns and creator partnerships" },
  { name: "UGC", detail: "Creative work with a clear brief and delivery path" },
  { name: "Meta Ads", detail: "Creator-led ad creative and campaign work" },
];

export default function Home() {
  return (
    <main>
      <header className="site-header">
        <Image src="/cosign-wordmark.png" alt="Cosign" width={2100} height={540} className="wordmark" priority />
        <nav aria-label="Main navigation">
          <a href="#work">What we cover</a>
        </nav>
      </header>

      <section className="hero" aria-labelledby="hero-title">
        <div className="hero-copy">
          <p className="eyebrow">For creators and brands</p>
          <h1 id="hero-title">Good work deserves a better home.</h1>
          <p className="hero-lede">
            Cosign brings campaign work, conversations, contracts, deliverables, and progress into one shared place.
          </p>
          <a className="primary-link" href="#work">Explore the work</a>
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

      <footer className="site-footer">
        <span>Cosign</span>
        <span>Product development is in progress.</span>
      </footer>
    </main>
  );
}
