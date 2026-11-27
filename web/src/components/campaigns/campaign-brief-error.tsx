"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { startTransition } from "react";
import styles from "./campaign-brief-error.module.css";

export function CampaignBriefError({ reset, directoryHref }: { reset: () => void; directoryHref: string }) {
  const router = useRouter();
  return <div className={styles.page}>
    <header className={styles.header}>
      <Link href="/" aria-label="Cosign home">Cosign</Link>
    </header>
    <main id="main-content" tabIndex={-1} className={styles.main} aria-labelledby="campaign-error-title">
      <h1 id="campaign-error-title">This campaign couldn’t load</h1>
      <p>Check your connection and try again. You can also return to the campaign directory.</p>
      <div className={styles.actions}>
        <button type="button" onClick={() => startTransition(() => { router.refresh(); reset(); })}>Try again</button>
        <Link href={directoryHref}>Browse campaigns</Link>
      </div>
    </main>
  </div>;
}
