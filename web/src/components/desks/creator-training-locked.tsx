import Link from "next/link";
import { DeskNavigation } from "@/components/desks/desk-navigation";
import styles from "./creator-training-locked.module.css";

export function CreatorTrainingLocked({ appearance, identityName, ready }: {
  appearance: "light" | "dark" | "system";
  identityName: string;
  ready: Record<string, boolean>;
}) {
  return <div className={`role-desk role-desk--creator role-desk--${appearance} creator-training-shell creator-training-shell--${appearance} ${styles.theme}`}>
    <a className="skip-link" href="#main-content">Skip to main content</a>
    <header className="creator-training-header">
      <Link href="/" aria-label="Cosign home"><img src="/cosign-wordmark-aligned.png" alt="Cosign"/></Link>
      <span>Creator</span>
    </header>
    <main className="creator-training" id="main-content" tabIndex={-1} aria-labelledby="creator-training-title">
      <section className={styles.status} aria-labelledby="creator-training-title">
        <span className={styles.lock} aria-hidden="true">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
            <rect x="4.5" y="10" width="15" height="11" rx="2"/>
            <path d="M8 10V7a4 4 0 0 1 8 0v3"/>
          </svg>
        </span>
        <div className={styles.statusCopy}>
          <h1 id="creator-training-title">Training</h1>
          <p>Video lessons and quizzes are being planned. Training is locked for now.</p>
        </div>
      </section>
    </main>
    <DeskNavigation role="creator" current="Training" ready={ready} identityName={identityName}/>
  </div>;
}
