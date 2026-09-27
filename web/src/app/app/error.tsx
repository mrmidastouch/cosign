"use client";

import Link from "next/link";
import { useEffect, useRef } from "react";
import styles from "./error.module.css";

export default function WorkspaceError({ reset }: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  const headingRef = useRef<HTMLHeadingElement>(null);

  useEffect(() => {
    headingRef.current?.focus({ preventScroll: true });
  }, []);

  return <main className={styles.screen} aria-labelledby="workspace-error-title">
    <div className={styles.content}>
      <p className={styles.eyebrow}>Your Cosign workspace</p>
      <h1 id="workspace-error-title" ref={headingRef} tabIndex={-1}>
        We couldn’t load this page.
      </h1>
      <p className={styles.detail}>
        Your account information could not be read right now. Try again to continue where you left off.
      </p>
      <div className={styles.actions}>
        <button className={styles.retry} type="button" onClick={reset}>Try again</button>
        <Link className={styles.support} href="/support">Get support</Link>
      </div>
    </div>
  </main>;
}
