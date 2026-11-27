"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { brandWorkEmailVerificationMessage, brandWorkEmailVerificationErrorCode,
  consumeBrandWorkEmailVerification } from "@/lib/supabase/brand-work-email-verification";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { emailAuthSignInHref } from "@/lib/supabase/email-auth-routing.mjs";
import styles from "./brand-work-email-verification-page.module.css";

const tokenPattern = /^[A-Za-z0-9_-]{43}$/;
const storageKey = "cosign:brand-work-email-verification:pending";
const verificationRoute = "/onboarding/brand/verify-email";
type ViewState = "loading" | "ready" | "checking" | "verified" | "failed" | "missing";

export function BrandWorkEmailVerification() {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const token = useRef<string | null>(null);
  const verifying = useRef(false);
  const [viewState, setViewState] = useState<ViewState>("loading");
  const [errorCode, setErrorCode] = useState<ReturnType<typeof brandWorkEmailVerificationErrorCode> | null>(null);
  const [canRetry, setCanRetry] = useState(false);

  const verify = useCallback(async () => {
    const pendingToken = token.current;
    if (!pendingToken || verifying.current) return;
    verifying.current = true;
    setViewState("checking");
    setErrorCode(null);
    try {
      await consumeBrandWorkEmailVerification(client, pendingToken);
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Best effort cleanup. */ }
      token.current = null;
      setCanRetry(false);
      setViewState("verified");
    } catch (error) {
      const code = brandWorkEmailVerificationErrorCode(error);
      setErrorCode(code);
      const terminal = code === "invalid_challenge" || code === "email_changed" || code === "already_verified";
      if (terminal) {
        try { window.sessionStorage.removeItem(storageKey); } catch { /* Best effort cleanup. */ }
        token.current = null;
        setCanRetry(false);
      } else {
        setCanRetry(code === "rate_limited" || code === "verification_unavailable");
      }
      setViewState("failed");
    } finally {
      verifying.current = false;
    }
  }, [client]);

  useEffect(() => {
    let candidate: string | null = null;
    const fragment = window.location.hash.slice(1);
    if (fragment) {
      candidate = new URLSearchParams(fragment).get("token");
      window.history.replaceState(null, "", `${window.location.pathname}${window.location.search}`);
    }
    if (!candidate) {
      try { candidate = window.sessionStorage.getItem(storageKey); } catch { /* The link can be reopened to retry. */ }
    }
    if (!candidate || !tokenPattern.test(candidate)) {
      try { window.sessionStorage.removeItem(storageKey); } catch { /* Best effort cleanup. */ }
      setErrorCode(candidate ? "invalid_challenge" : null);
      setViewState(candidate ? "failed" : "missing");
      return;
    }
    token.current = candidate;
    try { window.sessionStorage.setItem(storageKey, candidate); } catch { /* The current tab can still finish. */ }
    setViewState("ready");
  }, [verify]);

  const title = viewState === "verified" ? "Work email verified"
    : viewState === "ready" ? "Confirm your work email"
      : viewState === "missing" ? "Verification link not found"
        : viewState === "failed" && errorCode === "provider_not_configured" ? "Verification unavailable"
          : viewState === "failed" ? "Couldn’t verify this email"
            : "Checking verification link";

  let description: string;
  if (viewState === "verified") {
    description = "Your Brand work email is verified. Return to Brand setup to finish your profile.";
  } else if (viewState === "ready") {
    description = "Confirm to verify the work email saved in your Brand draft.";
  } else if (viewState === "missing") {
    description = "This page needs the link from your verification email. Return to Brand setup to request another.";
  } else if (viewState === "failed" && errorCode === "provider_not_configured") {
    description = "Work-email verification is not enabled in this environment. Your Brand draft is saved. Verification must be enabled before you can finish setup.";
  } else if (viewState === "failed" && errorCode === "auth_required") {
    description = "Sign in to the Cosign account that requested this link. You’ll return here to finish verification.";
  } else if (viewState === "failed" && errorCode) {
    description = brandWorkEmailVerificationMessage(errorCode);
  } else if (viewState === "checking" || viewState === "loading") {
    description = "Checking the one-time link against the work email saved in your Brand setup.";
  } else {
    description = "The verification link could not be checked.";
  }

  return (
    <main className={styles.shell}>
      <section className={styles.card} aria-labelledby="brand-email-verification-title"
        aria-busy={viewState === "loading" || viewState === "checking"}>
        <p className={styles.eyebrow}>Cosign · Brand setup</p>
        <h1 id="brand-email-verification-title">{title}</h1>
        <p className={styles.description} id="brand-email-verification-status" role="status">{description}</p>
        {viewState === "ready" && <button className={styles.primary} type="button" onClick={() => { void verify(); }}>
          Verify work email
        </button>}
        {viewState === "failed" && canRetry && <button className={styles.primary} type="button" onClick={() => { void verify(); }}>
          Retry verification
        </button>}
        {viewState === "failed" && errorCode === "auth_required" &&
          <Link className={styles.primary} href={emailAuthSignInHref(verificationRoute, "/onboarding")}>
            Sign in and return to verification
          </Link>}
        {viewState === "verified" && <Link className={styles.primary} href="/onboarding">Return to Brand setup</Link>}
        {viewState === "failed" && !canRetry && errorCode !== "auth_required" &&
          <Link className={styles.primary} href="/onboarding">Return to Brand setup</Link>}
        {viewState === "missing" && <Link className={styles.secondary} href="/onboarding">Open Brand setup</Link>}
      </section>
    </main>
  );
}
