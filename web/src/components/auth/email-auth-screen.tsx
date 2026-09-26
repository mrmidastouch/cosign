"use client";

import Image from "next/image";
import Link from "next/link";
import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { ONBOARDING_INTRO_COOKIE_NAME } from "@/lib/onboarding-intro";
import {
  requestPasswordRecovery, resolveEmailAuthReturnTo, signInWithEmail, signUpWithEmail,
  type EmailSignupOutcome,
} from "@/lib/supabase/email-auth";

type EmailAuthServices = {
  signUp: (email: string, password: string, redirectTo: string) => Promise<EmailSignupOutcome>;
  signIn: (email: string, password: string) => Promise<string>;
  recover: (email: string, redirectTo: string) => Promise<void>;
};

type Props = {
  services: EmailAuthServices;
  onAuthenticated: (flow: "signup" | "signin") => void;
  recoveryReady?: boolean;
  signupReady: boolean;
  siteOrigin: string | null;
  returnTo?: string;
  introCompleted?: boolean;
  initialMode?: "intro" | "signin";
};

const onboardingIntroSlides = [
  {
    title: "Creator and brand work, together.",
    description: "Keep campaign briefs, conversations, and deliverables in one shared place.",
  },
  {
    title: "Start with your role.",
    description: "Choose Creator or Brand to set up the workspace that fits how you work.",
  },
];

export function ConnectedEmailAuth({ siteOrigin, signupReady = false, recoveryReady = false,
  returnTo = "/onboarding", introCompleted = false, initialMode = "intro" }: {
  siteOrigin: string | null;
  signupReady: boolean;
  recoveryReady?: boolean;
  returnTo?: string;
  introCompleted?: boolean;
  initialMode?: "intro" | "signin";
}) {
  const services = useMemo<EmailAuthServices>(() => {
    const client = createBrowserSupabaseClient();
    return {
      signUp: (email, password, redirectTo) => signUpWithEmail(client, email, password, redirectTo),
      signIn: (email, password) => signInWithEmail(client, email, password),
      recover: (email, redirectTo) => requestPasswordRecovery(client, email, redirectTo),
    };
  }, []);
  const safeReturnTo = resolveEmailAuthReturnTo(returnTo);
  const safeSignupReturnTo = safeReturnTo === "/app/support" || safeReturnTo === "/app/support?mode=bug"
    ? safeReturnTo : "/onboarding";
  return <EmailAuthScreen services={services} siteOrigin={siteOrigin}
    signupReady={signupReady}
    recoveryReady={recoveryReady}
    introCompleted={introCompleted}
    initialMode={initialMode}
    returnTo={safeReturnTo}
    onAuthenticated={(flow) => window.location.assign(
      flow === "signup" ? safeSignupReturnTo : safeReturnTo,
    )} />;
}

export function EmailAuthScreen({ services, onAuthenticated, siteOrigin, recoveryReady = false,
  signupReady = false, returnTo = "/onboarding", introCompleted = false,
  initialMode = "intro" }: Props) {
  type Mode = "intro" | "welcome" | "signup" | "signin" | "recovery";
  const [mode, setMode] = useState<Mode>(initialMode === "signin"
    ? "signin" : introCompleted ? "welcome" : "intro");
  const [introSlideIndex, setIntroSlideIndex] = useState(0);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [confirmation, setConfirmation] = useState(false);
  const [recoveryRequested, setRecoveryRequested] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [errorField, setErrorField] = useState<"email" | "password" | null>(null);
  const introTitleRef = useRef<HTMLHeadingElement>(null);
  const welcomeTitleRef = useRef<HTMLHeadingElement>(null);
  const pendingIntroFocus = useRef<"intro" | "welcome" | null>(null);

  useEffect(() => {
    const target = pendingIntroFocus.current;
    if (target === "intro" && mode === "intro") introTitleRef.current?.focus({ preventScroll: true });
    if (target === "welcome" && mode === "welcome") welcomeTitleRef.current?.focus({ preventScroll: true });
    pendingIntroFocus.current = null;
  }, [introSlideIndex, mode]);

  function advanceIntro() {
    if (introSlideIndex >= onboardingIntroSlides.length - 1) {
      completeIntro();
      return;
    }
    pendingIntroFocus.current = "intro";
    setIntroSlideIndex((current) => Math.min(current + 1, onboardingIntroSlides.length - 1));
  }

  function goBackInIntro() {
    if (introSlideIndex <= 0) return;
    pendingIntroFocus.current = "intro";
    setIntroSlideIndex((current) => Math.max(0, current - 1));
  }

  function completeIntro() {
    const secure = window.location.protocol === "https:" ? "; Secure" : "";
    document.cookie = `${ONBOARDING_INTRO_COOKIE_NAME}=1; Path=/; Max-Age=31536000; SameSite=Lax${secure}`;
    pendingIntroFocus.current = "welcome";
    setMode("welcome");
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy) return;
    const address = email.trim();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)) {
      setError("Enter a valid email address.");
      setErrorField("email");
      return;
    }
    if (mode === "signup" && password.length < 8) {
      setError("Use a password with at least 8 characters.");
      setErrorField("password");
      return;
    }
    if (mode !== "recovery" && !password) {
      setError("Enter your password.");
      setErrorField("password");
      return;
    }

    setBusy(true);
    setError(null);
    setErrorField(null);
    try {
      if (mode === "recovery") {
        if (!recoveryReady || !siteOrigin) throw new Error("Password recovery is unavailable.");
        const redirectTo = new URL(
          "/auth/callback?flow=recovery", siteOrigin
        ).toString();
        await services.recover(address, redirectTo);
        setPassword("");
        setRecoveryRequested(true);
      } else if (mode === "signup") {
        if (!signupReady || !siteOrigin) throw new Error("Account creation is not available yet.");
        const callback = new URL("/auth/callback", siteOrigin);
        if (returnTo === "/app/support" || returnTo === "/app/support?mode=bug") {
          callback.searchParams.set("next", returnTo);
        }
        const redirectTo = callback.toString();
        const outcome = await services.signUp(address, password, redirectTo);
        setPassword("");
        if (outcome.kind === "confirmation_required") {
          setConfirmation(true);
        } else {
          onAuthenticated("signup");
        }
      } else {
        await services.signIn(address, password);
        setPassword("");
        onAuthenticated("signin");
      }
    } catch (cause) {
      const message = cause instanceof Error ? cause.message : "";
      setError(/email not confirmed/i.test(message)
        ? "Confirm your email using the message we sent, then sign in."
        : mode === "recovery"
          ? "We couldn’t request a reset link. Please try again."
        : mode === "signup"
          ? "We couldn’t create your account. Check your details and try again."
          : "We couldn’t sign you in. Check your details and try again.");
      setErrorField(null);
    } finally {
      setBusy(false);
    }
  }

  function switchMode(next: Exclude<Mode, "intro">) {
    setMode(next);
    setConfirmation(false);
    setRecoveryRequested(false);
    setError(null);
    setErrorField(null);
    setPassword("");
  }

  return (
    <main className="email-auth" aria-labelledby="email-auth-title">
      <div className="email-auth__inner">
        <div className={`email-auth__mark${mode === "intro" ? " email-auth__mark--intro" : ""}`}>
          <Image src="/cosign-icon.png" alt="Cosign" width={142} height={142} priority />
        </div>
        {recoveryRequested ? <>
          <h1 id="email-auth-title">Check your email.</h1>
          <p className="email-auth__intro">If an account exists for {email.trim()}, a password reset link will arrive. It may take a few minutes.</p>
          <button className="email-auth__pill email-auth__pill--email" type="button"
            onClick={() => switchMode("signin")}>Return to sign in</button>
        </> : confirmation ? <>
          <h1 id="email-auth-title">Check your email.</h1>
          <p className="email-auth__intro">Open the confirmation link sent to {email.trim()}. Once confirmed, you can continue your Cosign setup.</p>
          <button className="email-auth__pill email-auth__pill--email" type="button" onClick={() => switchMode("signin")}>Sign in after confirming</button>
        </> : mode === "intro" ? <>
          <section key={introSlideIndex} className="email-auth__intro-slide"
            aria-label={`Introduction page ${introSlideIndex + 1} of ${onboardingIntroSlides.length}`}>
            <h1 id="email-auth-title" ref={introTitleRef} tabIndex={-1}>
              {onboardingIntroSlides[introSlideIndex].title}
            </h1>
            <p className="email-auth__intro">{onboardingIntroSlides[introSlideIndex].description}</p>
            <p className="email-auth__intro-page" aria-hidden="true">
              Page {introSlideIndex + 1} of {onboardingIntroSlides.length}
            </p>
            <div className="email-auth__intro-progress" role="progressbar"
              aria-label="Introduction progress"
              aria-valuemin={1}
              aria-valuemax={onboardingIntroSlides.length}
              aria-valuenow={introSlideIndex + 1}
              aria-valuetext={`Page ${introSlideIndex + 1} of ${onboardingIntroSlides.length}`}>
              <span aria-hidden="true" style={{ width: `${((introSlideIndex + 1) / onboardingIntroSlides.length) * 100}%` }} />
            </div>
          </section>
          <div className="email-auth__intro-controls">
            {introSlideIndex > 0
              ? <button type="button" onClick={goBackInIntro}>← Back</button>
              : <span aria-hidden="true" />}
            <button type="button" onClick={completeIntro}>Skip introduction</button>
          </div>
          <button className="email-auth__pill email-auth__pill--email" type="button" onClick={advanceIntro}>
            Continue
          </button>
        </> : mode === "welcome" ? <>
          <h1 id="email-auth-title" ref={welcomeTitleRef}>Get cosigned.</h1>
          <p className="email-auth__intro">One place to connect creator and brand work, from the first brief to the final result.</p>
          <div className="email-auth__actions">
            <button className="email-auth__pill email-auth__pill--apple" type="button" disabled>Continue with Apple</button>
            <button className="email-auth__pill email-auth__pill--google" type="button" disabled>Continue with Google</button>
            <button className="email-auth__pill email-auth__pill--email" type="button" onClick={() => switchMode("signup")}>Continue with email</button>
            <p className="email-auth__provider-note">Google and Apple only share sign-in details; Cosign cannot read your inbox. Setup isn’t complete yet.</p>
          </div>
          <button className="email-auth__text-action" type="button" onClick={() => switchMode("signin")}>Already have an account? Sign in</button>
        </> : mode === "signup" && !signupReady ? <>
          <button className="email-auth__back" type="button" onClick={() => switchMode("welcome")}>← Back</button>
          <h1 id="email-auth-title">Create your account.</h1>
          <p className="email-auth__intro">Use email to start your Creator or Brand setup.</p>
          <div className="email-auth__gate" role="status">
            <h2>Email sign-up isn’t available yet.</h2>
            <p>Cosign needs the email confirmation and website callback settings verified before it can safely create accounts. Nothing entered here creates or saves an account.</p>
            <ul>
              <li>Confirmation email delivery and template</li>
              <li>Website callback URL in Supabase Auth</li>
            </ul>
          </div>
          <button className="email-auth__text-action" type="button" onClick={() => switchMode("signin")}>Already have an account? Sign in</button>
        </> : <>
          <button className="email-auth__back" type="button" disabled={busy} onClick={() => switchMode("welcome")}>← Back</button>
          <h1 id="email-auth-title">{mode === "signup" ? "Create your account."
            : mode === "recovery" ? "Reset your password." : "Welcome back."}</h1>
          <p className="email-auth__intro">{mode === "signup"
            ? "Use email to start your Creator or Brand setup."
            : mode === "recovery"
              ? "Enter your account email to request a reset link."
              : "Sign in to resume your saved Cosign setup."}</p>
          <form className="email-auth__form" onSubmit={submit} noValidate aria-busy={busy}>
            <label htmlFor="email-auth-email">Email address</label>
            <input id="email-auth-email" type="email" inputMode="email" autoComplete="email" autoCapitalize="none"
              autoCorrect="off" spellCheck={false} required value={email} disabled={busy}
              aria-invalid={errorField === "email" || undefined}
              aria-describedby={errorField === "email" ? "email-auth-error" : undefined}
              onChange={(event) => { setEmail(event.target.value); setError(null); setErrorField(null); }} />
            {mode !== "recovery" && <>
              <label htmlFor="email-auth-password">Password</label>
              <input id="email-auth-password" type="password"
                autoComplete={mode === "signup" ? "new-password" : "current-password"}
                required value={password} disabled={busy}
                aria-invalid={errorField === "password" || undefined}
                aria-describedby={errorField === "password" ? "email-auth-error" : undefined}
                onChange={(event) => { setPassword(event.target.value); setError(null); setErrorField(null); }} />
            </>}
            {error && <p id="email-auth-error" className="email-auth__error" role="alert">{error}</p>}
            <button className="email-auth__pill email-auth__pill--email" type="submit" disabled={busy || (mode === "signup" && !signupReady)}>
              {busy ? "Please wait…" : mode === "signup" ? "Create account"
                : mode === "recovery" ? "Send reset link" : "Sign in"}
            </button>
          </form>
          {mode === "signin" && recoveryReady &&
            <button className="email-auth__text-action" type="button" disabled={busy}
              onClick={() => switchMode("recovery")}>Forgot password?</button>}
          <button className="email-auth__text-action" type="button" disabled={busy}
            onClick={() => switchMode(mode === "signup" ? "signin"
              : mode === "recovery" ? "signin" : "signup")}>
            {mode === "signup" ? "Already have an account? Sign in"
              : mode === "recovery" ? "Back to sign in"
                : "New to Cosign? Create an account"}
          </button>
        </>}
        <p className="email-auth__legal">Final policies are not published yet. Read the current <Link href="/privacy">privacy status</Link>, <Link href="/terms">terms status</Link>, <Link href="/community-guidelines">community status</Link>, and <Link href="/account-deletion">account-deletion status</Link>.</p>
      </div>
    </main>
  );
}
