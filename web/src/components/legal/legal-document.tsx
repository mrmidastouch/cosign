import { SiteFooter, SiteHeader } from "@/components/public-shell";
import publicStyles from "@/app/public-pages.module.css";
import styles from "./legal-document.module.css";

export const LEGAL_EFFECTIVE_DATE = "December 11, 2026";
export const SUPPORT_EMAIL = "support@join-cosign.com";

export type LegalSection = {
  heading: string;
  paragraphs?: string[];
  items?: string[];
  after?: string[];
};

function renderLegalText(text: string) {
  if (!text.includes(SUPPORT_EMAIL)) return text;
  const parts = text.split(SUPPORT_EMAIL);
  return parts.flatMap((part, idx) =>
    idx < parts.length - 1
      ? [part, <a key={`email-${idx}`} href={`mailto:${SUPPORT_EMAIL}`}>{SUPPORT_EMAIL}</a>]
      : [part],
  );
}

export function LegalDocument({
  id,
  title,
  intro,
  sections,
}: {
  id: string;
  title: string;
  intro: string;
  sections: LegalSection[];
}) {
  return (
    <div className={publicStyles.site}>
      <SiteHeader />
      <main id="main-content" tabIndex={-1} className={styles.page} aria-labelledby={`${id}-title`}>
        <header className={styles.heading}>
          <h1 id={`${id}-title`}>{title}</h1>
          <p className={styles.meta}>Effective {LEGAL_EFFECTIVE_DATE}</p>
          <p className={styles.intro}>{intro}</p>
        </header>
        {sections.map((section, index) => (
          <section className={styles.section} key={section.heading} aria-labelledby={`${id}-s${index + 1}`}>
            <h2 id={`${id}-s${index + 1}`}>
              {index + 1}. {section.heading}
            </h2>
            {section.paragraphs?.map((text) => <p key={text}>{renderLegalText(text)}</p>)}
            {section.items && (
              <ul>
                {section.items.map((item) => <li key={item}>{renderLegalText(item)}</li>)}
              </ul>
            )}
            {section.after?.map((text) => <p key={text}>{renderLegalText(text)}</p>)}
          </section>
        ))}
      </main>
      <SiteFooter />
    </div>
  );
}
