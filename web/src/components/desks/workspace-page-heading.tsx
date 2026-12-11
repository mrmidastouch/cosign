import type { ReactNode } from "react";
import styles from "./workspace-page-heading.module.css";

type WorkspacePageHeadingProps = {
  eyebrow?: ReactNode;
  title: ReactNode;
  description?: ReactNode;
  actions?: ReactNode;
  id?: string;
  className?: string;
};

export function WorkspacePageHeading({ eyebrow, title, description, actions, id, className }: WorkspacePageHeadingProps) {
  const headingClass = [styles.heading, className]
    .filter(Boolean).join(" ");

  return <div className={headingClass} data-workspace-page-heading>
    <div className={styles.copy}>
      {eyebrow && <p className={styles.eyebrow}>{eyebrow}</p>}
      <h1 id={id} className={styles.title} data-workspace-page-title>{title}</h1>
      {description && <p className={styles.description}>{description}</p>}
    </div>
    {actions && <div className={styles.actions}>{actions}</div>}
  </div>;
}
