"use client";

import { useMemo, useState, type FormEvent } from "react";
import Link from "next/link";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { updateRecoveredPassword } from "@/lib/supabase/email-auth";

export function NewPasswordScreen({ appearance = "system" }: {
  appearance?: "light" | "dark" | "system";
}) {
  const client = useMemo(() => createBrowserSupabaseClient(), []);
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
      setError("Use a password with at least 8 characters.");
      setErrorField("password");
      return;
    }
    if (password !== confirmation) {
      setError("The passwords do not match.");
      setErrorField("confirmation");
      return;
    }
    setBusy(true);
    setError(null);
    setErrorField(null);
    try {
      await updateRecoveredPassword(client, password);
      setPassword("");
      setConfirmation("");
      setComplete(true);
    } catch (cause) {
      setError(cause instanceof Error && cause.message.includes("recovery session")
        ? "This reset link has expired. Request a new link from Sign in."
        : "Your password could not be updated. Please try again.");
      setErrorField(null);
    } finally {
      setBusy(false);
    }
  }

  return <main className={`email-auth email-auth--${appearance}`} aria-labelledby="email-auth-title">
    <div className="email-auth__inner">
      {complete ? <>
        <h1 id="email-auth-title">Password updated.</h1>
        <p className="email-auth__intro">Your new password was saved. Continue to your Cosign setup.</p>
        <Link className="email-auth__pill email-auth__pill--email" href="/onboarding">
          Continue
        </Link>
      </> : <>
        <h1 id="email-auth-title">Choose a new password.</h1>
        <p className="email-auth__intro">Use at least 8 characters.</p>
        <form className="email-auth__form" onSubmit={submit} noValidate aria-busy={busy}>
          <label htmlFor="recovery-password">New password</label>
          <input id="recovery-password" type="password" autoComplete="new-password" required minLength={8}
            value={password} disabled={busy}
            aria-invalid={errorField === "password" || undefined}
            aria-describedby={errorField === "password" ? "recovery-password-error" : undefined}
            onChange={(event) => { setPassword(event.target.value); setError(null); setErrorField(null); }} />
          <label htmlFor="recovery-confirmation">Confirm new password</label>
          <input id="recovery-confirmation" type="password" autoComplete="new-password" required
            value={confirmation} disabled={busy}
            aria-invalid={errorField === "confirmation" || undefined}
            aria-describedby={errorField === "confirmation" ? "recovery-password-error" : undefined}
            onChange={(event) => { setConfirmation(event.target.value); setError(null); setErrorField(null); }} />
          {error && <p id="recovery-password-error" className="email-auth__error" role="alert">{error}</p>}
          <button className="email-auth__pill email-auth__pill--email"
            type="submit" disabled={busy}>
            {busy ? "Saving…" : "Save new password"}
          </button>
        </form>
        <Link className="email-auth__text-action" href="/auth?mode=signin">Back to sign in</Link>
      </>}
    </div>
  </main>;
}
