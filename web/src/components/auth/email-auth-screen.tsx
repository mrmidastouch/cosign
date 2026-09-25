"use client";

import Image from "next/image";
import { useMemo, useState, type FormEvent } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { signInWithEmail, signUpWithEmail, type EmailSignupOutcome } from "@/lib/supabase/email-auth";

type EmailAuthServices = {
  signUp: (email: string, password: string, redirectTo: string) => Promise<EmailSignupOutcome>;
  signIn: (email: string, password: string) => Promise<string>;
};

type Props = {
  services: EmailAuthServices;
  onAuthenticated: () => void;
};

export function ConnectedEmailAuth() {
  const services = useMemo<EmailAuthServices>(() => {
    const client = createBrowserSupabaseClient();
    return {
      signUp: (email, password, redirectTo) => signUpWithEmail(client, email, password, redirectTo),
      signIn: (email, password) => signInWithEmail(client, email, password),
    };
  }, []);
  return <EmailAuthScreen services={services} onAuthenticated={() => window.location.assign("/onboarding")} />;
}

export function EmailAuthScreen({ services, onAuthenticated }: Props) {
  const [mode, setMode] = useState<"welcome" | "signup" | "signin">("welcome");
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [confirmation, setConfirmation] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    const address = email.trim();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)) {
      setError("Enter a valid email address.");
      return;
    }
    if (mode === "signup" && password.length < 8) {
      setError("Use a password with at least 8 characters.");
      return;
    }
    if (!password) {
      setError("Enter your password.");
      return;
    }

    setBusy(true);
    setError(null);
    try {
      if (mode === "signup") {
        const redirectTo = new URL("/auth/callback", window.location.origin).toString();
        const outcome = await services.signUp(address, password, redirectTo);
        setPassword("");
        if (outcome.kind === "confirmation_required") {
          setConfirmation(true);
        } else {
          onAuthenticated();
        }
      } else {
        await services.signIn(address, password);
        setPassword("");
        onAuthenticated();
      }
    } catch (cause) {
      const message = cause instanceof Error ? cause.message : "";
      setError(/email not confirmed/i.test(message)
        ? "Confirm your email using the message we sent, then sign in."
        : mode === "signup"
          ? "We couldn’t create your account. Check your details and try again."
          : "We couldn’t sign you in. Check your details and try again.");
    } finally {
      setBusy(false);
    }
  }

  function switchMode(next: "welcome" | "signup" | "signin") {
    setMode(next);
    setConfirmation(false);
    setError(null);
    setPassword("");
  }

  return (
    <main className="email-auth" aria-labelledby="email-auth-title">
      <div className="email-auth__inner">
        <div className="email-auth__mark"><Image src="/cosign-icon.png" alt="Cosign" width={142} height={142} priority /></div>
        {confirmation ? <>
          <h1 id="email-auth-title">Check your email.</h1>
          <p className="email-auth__intro">Open the confirmation link sent to {email.trim()}. Once confirmed, you can continue your Cosign setup.</p>
          <button className="email-auth__pill email-auth__pill--email" type="button" onClick={() => switchMode("signin")}>Sign in after confirming</button>
        </> : mode === "welcome" ? <>
          <h1 id="email-auth-title">Get cosigned.</h1>
          <p className="email-auth__intro">One place to connect creator and brand work, from the first brief to the final result.</p>
          <div className="email-auth__actions">
            <button className="email-auth__pill email-auth__pill--apple" type="button" disabled>Continue with Apple <span>Coming soon</span></button>
            <button className="email-auth__pill email-auth__pill--google" type="button" disabled>Continue with Google <span>Coming soon</span></button>
            <button className="email-auth__pill email-auth__pill--email" type="button" onClick={() => switchMode("signup")}>Continue with email</button>
          </div>
          <button className="email-auth__text-action" type="button" onClick={() => switchMode("signin")}>Already have an account? Sign in</button>
        </> : <>
          <button className="email-auth__back" type="button" disabled={busy} onClick={() => switchMode("welcome")}>← Back</button>
          <h1 id="email-auth-title">{mode === "signup" ? "Create your account." : "Welcome back."}</h1>
          <p className="email-auth__intro">{mode === "signup" ? "Use email to start your Creator or Brand setup." : "Sign in to resume your saved Cosign setup."}</p>
          <form className="email-auth__form" onSubmit={submit} noValidate>
            <label htmlFor="email-auth-email">Email address</label>
            <input id="email-auth-email" type="email" inputMode="email" autoComplete="email" value={email} disabled={busy}
              onChange={(event) => { setEmail(event.target.value); setError(null); }} />
            <label htmlFor="email-auth-password">Password</label>
            <input id="email-auth-password" type="password" autoComplete={mode === "signup" ? "new-password" : "current-password"}
              value={password} disabled={busy} onChange={(event) => { setPassword(event.target.value); setError(null); }} />
            {error && <p className="email-auth__error" role="alert">{error}</p>}
            <button className="email-auth__pill email-auth__pill--email" type="submit" disabled={busy}>
              {busy ? "Please wait…" : mode === "signup" ? "Create account" : "Sign in"}
            </button>
          </form>
          <button className="email-auth__text-action" type="button" disabled={busy}
            onClick={() => switchMode(mode === "signup" ? "signin" : "signup")}>
            {mode === "signup" ? "Already have an account? Sign in" : "New to Cosign? Create an account"}
          </button>
        </>}
        <p className="email-auth__legal">Terms and Privacy pages are being finalized before public signup.</p>
      </div>
    </main>
  );
}
