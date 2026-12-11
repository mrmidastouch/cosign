"use client";

import Link from "next/link";
import { useEffect, useRef } from "react";
import styles from "./error.module.css";

export default function WorkspaceError() {
  const headingRef = useRef<HTMLHeadingElement>(null);

  useEffect(() => {
    headingRef.current?.focus({ preventScroll: true });
  }, []);

  return <main className={styles.screen} aria-labelledby="workspace-error-title">
    <div className={styles.content}>
      <p className={styles.eyebrow}>Cosign</p>
      <h1 id="workspace-error-title" ref={headingRef} tabIndex={-1}>
        We couldn’t load this page.
      </h1>
      <p className={styles.detail}>
        This page is temporarily unavailable. Try again to reload it.
      </p>
      <div className={styles.actions}>
        <button className={styles.retry} type="button" onClick={() => window.location.reload()}>Try again</button>
        <Link className={styles.support} href="/support">Get support</Link>
      </div>
    </div>
  </main>;
}
