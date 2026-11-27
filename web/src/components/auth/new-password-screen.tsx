"use client";

import { useMemo, useRef, useState, type FormEvent } from "react";
import Image from "next/image";
import Link from "next/link";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { emailAuthSignInHref, RecoverySessionOwnerChangedError, updateRecoveredPassword } from "@/lib/supabase/email-auth";
import styles from "./new-password-screen.module.css";

type Appearance = "light" | "dark" | "system";

function LockMark({ complete = false }: { complete?: boolean }) {
  return <span className={`${styles.mark}${complete ? ` ${styles.markComplete}` : ""}`} aria-hidden="true">
    {complete ? <svg viewBox="0 0 24 24" fill="none">
      <path d="m5.5 12.5 4.1 4.1L18.7 7.7" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" />
    </svg> : <svg viewBox="0 0 24 24" fill="none">
      <rect x="5.2" y="10.2" width="13.6" height="10.2" rx="2.4" stroke="currentColor" strokeWidth="1.8" />
      <path d="M8.1 10.2V7.6a3.9 3.9 0 0 1 7.8 0v2.6" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" />
      <circle cx="12" cy="15.1" r="1.1" fill="currentColor" />
    </svg>}
  </span>;
}

export function NewPasswordScreen({ appearance = "system", expectedUserId, returnTo }: {
  appearance?: Appearance;
  expectedUserId: string;
  returnTo: string;
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
  const signInHref = emailAuthSignInHref(returnTo);
  const passwordRef = useRef<HTMLInputElement>(null);
  const confirmationRef = useRef<HTMLInputElement>(null);
  const [password, setPassword] = useState("");
  const [confirmation, setConfirmation] = useState("");
  const [busy, setBusy] = useState(false);
  const [complete, setComplete] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [errorField, setErrorField] = useState<"password" | "confirmation" | null>(null);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    if (password.length < 8) {
      setError("Use at least 8 characters.");
      setErrorField("password");
      passwordRef.current?.focus();
      return;
    }
    if (password !== confirmation) {
      setError("The passwords do not match.");
      setErrorField("confirmation");
      confirmationRef.current?.focus();
      return;
    }

    setBusy(true);
    setError(null);
    setErrorField(null);
    try {
      await updateRecoveredPassword(client, password, expectedUserId);
      setPassword("");
      setConfirmation("");
      setComplete(true);
    } catch (cause) {
      setError(cause instanceof RecoverySessionOwnerChangedError
        ? "Your sign-in changed while this page was open. Reopen the password reset link to continue."
        : cause instanceof Error && cause.message.includes("recovery session")
          ? "This reset link has expired. Request a new one from sign in."
          : "Your password could not be updated. Please try again.");
      setErrorField(null);
    } finally {
      setBusy(false);
    }
  }

  return <main className={`${styles.page} ${styles[appearance]}`} aria-labelledby="recovery-title">
    <div className={styles.inner}>
      <Link className={styles.wordmark} href="/" aria-label="Cosign home">
        <Image
          src="/cosign-wordmark-aligned.png"
          alt=""
          width={2100}
          height={540}
          className={styles.wordmarkImage}
          priority
        />
      </Link>

      <section className={styles.panel} aria-labelledby="recovery-title">
        <div className={styles.heading}>
          <LockMark complete={complete} />
          <div>
            <p className={styles.eyebrow}>Account security</p>
            <h1 id="recovery-title">{complete ? "Password updated" : "Choose a new password"}</h1>
          </div>
        </div>

        {complete ? <div className={styles.result} role="status">
          <p>Your new password is saved.</p>
          <Link className={styles.primary} href={signInHref}>Continue</Link>
        </div> : <>
          <p className={styles.intro}>Use at least 8 characters.</p>
          <form className={styles.form} onSubmit={submit} noValidate aria-busy={busy}>
            <div className={styles.field}>
              <label htmlFor="recovery-password">New password</label>
              <input ref={passwordRef} id="recovery-password" type="password" autoComplete="new-password"
                enterKeyHint="next" required minLength={8} value={password} disabled={busy}
                aria-invalid={errorField === "password" || undefined}
                aria-describedby={errorField === "password" ? "recovery-password-error" : undefined}
                onChange={(event) => { setPassword(event.target.value); setError(null); setErrorField(null); }} />
            </div>
            <div className={styles.field}>
              <label htmlFor="recovery-confirmation">Confirm new password</label>
              <input ref={confirmationRef} id="recovery-confirmation" type="password" autoComplete="new-password"
                enterKeyHint="done" required value={confirmation} disabled={busy}
                aria-invalid={errorField === "confirmation" || undefined}
                aria-describedby={errorField === "confirmation" ? "recovery-password-error" : undefined}
                onChange={(event) => { setConfirmation(event.target.value); setError(null); setErrorField(null); }} />
            </div>
            {error && <p id="recovery-password-error" className={styles.error} role="alert">{error}</p>}
            <button className={styles.primary} type="submit" disabled={busy}>
              {busy ? "Saving…" : "Save password"}
            </button>
          </form>
          <Link className={styles.secondary} href={signInHref}>Back to sign in</Link>
        </>}
      </section>
    </div>
  </main>;
}
