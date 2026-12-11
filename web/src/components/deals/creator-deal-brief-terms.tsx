import type { creatorDealBriefTerms } from "@/lib/creator-deal-brief-terms";
import styles from "./creator-deal-brief-terms.module.css";

export function CreatorDealBriefTerms({ groups, heading: Heading, className }: {
  groups: ReturnType<typeof creatorDealBriefTerms>;
  heading: "h3" | "h4";
  className: string;
}) {
  return groups.map((group) => <section key={group.label} className={className}>
    <Heading>{group.label}</Heading>
    <dl className={styles.terms}>
      {group.terms.map((term) => <div key={term.label}>
        <dt>{term.label}</dt>
        <dd>{term.href
          ? <a href={term.href} target="_blank" rel="noopener noreferrer">
              {term.value} <span className="visually-hidden">(opens in a new tab)</span>
            </a>
          : term.value}</dd>
      </div>)}
    </dl>
  </section>);
}
