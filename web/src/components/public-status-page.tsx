import { SiteFooter, SiteHeader } from "@/components/public-shell";

type PublicStatusPageProps = {
  title: string;
  intro: string;
  sections: Array<{ heading: string; body: string }>;
};

export function PublicStatusPage({ title, intro, sections }: PublicStatusPageProps) {
  return (
    <>
      <SiteHeader />
      <main id="main-content" tabIndex={-1} className="public-status" aria-labelledby="public-status-title">
        <p className="eyebrow">Pre-launch status</p>
        <h1 id="public-status-title">{title}</h1>
        <div className="public-status__notice" role="note">
          <strong>{intro}</strong>
          <p>This notice is not a final policy or legal advice.</p>
        </div>
        {sections.map(({ heading, body }) => (
          <section key={heading} aria-labelledby={`public-status-${heading.toLowerCase().replaceAll(" ", "-")}`}>
            <h2 id={`public-status-${heading.toLowerCase().replaceAll(" ", "-")}`}>{heading}</h2>
            <p>{body}</p>
          </section>
        ))}
      </main>
      <SiteFooter />
    </>
  );
}
