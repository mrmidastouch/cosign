import { SiteFooter, SiteHeader } from "@/components/public-shell";
import styles from "./public-status-page.module.css";

type PublicStatusPageProps = {
  title: string;
  intro: string;
  sections: Array<{ heading: string; body: string }>;
};

export function PublicStatusPage({ title, intro, sections }: PublicStatusPageProps) {
  return (
    <>
      <SiteHeader />
      <main id="main-content" tabIndex={-1} className={`public-status ${styles.status}`} aria-labelledby="public-status-title">
        <h1 id="public-status-title">{title}</h1>
        <div className="public-status__notice" role="note">
          <strong>{intro}</strong>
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
