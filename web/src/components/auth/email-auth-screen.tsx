"use client";

import Image from "next/image";
import Link from "next/link";
import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import { ONBOARDING_INTRO_COOKIE_NAME } from "@/lib/onboarding-intro";
import {
  requestPasswordRecovery, resendSignupConfirmation, resolveEmailAuthReturnTo,
  signInWithEmail, signUpWithEmail,
  type EmailSignupOutcome,
} from "@/lib/supabase/email-auth";
import { resolveEmailAuthFocusTarget, type EmailAuthMode } from "@/lib/email-auth-focus";
import { startSocialAuth, type SocialAuthProvider } from "@/lib/supabase/social-auth";

type EmailAuthServices = {
  signUp: (email: string, password: string, redirectTo: string) => Promise<EmailSignupOutcome>;
  resendSignupConfirmation: (email: string, redirectTo: string) => Promise<void>;
  signIn: (email: string, password: string) => Promise<string>;
  recover: (email: string, redirectTo: string) => Promise<void>;
  socialSignIn: (provider: SocialAuthProvider, siteOrigin: string, returnTo: string) => Promise<void>;
};

type SocialAuthProviders = Record<SocialAuthProvider, boolean>;

type Props = {
  services: EmailAuthServices;
  onAuthenticated: (flow: "signup" | "signin") => void;
  recoveryReady?: boolean;
  signupReady: boolean;
  accountlessPreviewReady?: boolean;
  socialAuthProviders?: SocialAuthProviders;
  siteOrigin: string | null;
  returnTo?: string;
  introCompleted?: boolean;
  initialMode?: "intro" | "signin" | "signup";
  initialError?: string | null;
  confirmationLinkFailed?: boolean;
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

export function ConnectedEmailAuth({ siteOrigin, signupReady = false, accountlessPreviewReady = false, recoveryReady = false,
  socialAuthProviders = { apple: false, google: false },
  returnTo = "/onboarding", introCompleted = false, initialMode = "intro", initialError = null,
  confirmationLinkFailed = false }: {
  siteOrigin: string | null;
  accountlessPreviewReady: boolean;
  signupReady: boolean;
  socialAuthProviders?: SocialAuthProviders;
  recoveryReady?: boolean;
  returnTo?: string;
  introCompleted?: boolean;
  initialMode?: "intro" | "signin" | "signup";
  initialError?: string | null;
  confirmationLinkFailed?: boolean;
}) {
  const services = useMemo<EmailAuthServices>(() => {
    const client = createBrowserSupabaseClient();
    return {
      signUp: (email, password, redirectTo) => signUpWithEmail(client, email, password, redirectTo, siteOrigin),
      resendSignupConfirmation: (email, redirectTo) => resendSignupConfirmation(client, email, redirectTo, siteOrigin),
      signIn: (email, password) => signInWithEmail(client, email, password),
      recover: (email, redirectTo) => requestPasswordRecovery(client, email, redirectTo, siteOrigin),
      socialSignIn: (provider, origin, next) => startSocialAuth(client, provider, origin, next),
    };
  }, [siteOrigin]);
  const safeReturnTo = resolveEmailAuthReturnTo(returnTo);
  const safeSignupReturnTo = safeReturnTo === "/app/support" || safeReturnTo === "/app/support?mode=bug"
    ? safeReturnTo : "/onboarding";
  return <EmailAuthScreen services={services} siteOrigin={siteOrigin}
    accountlessPreviewReady={accountlessPreviewReady}
    signupReady={signupReady}
    recoveryReady={recoveryReady}
    socialAuthProviders={socialAuthProviders}
    introCompleted={introCompleted}
    initialMode={initialMode}
    initialError={initialError}
    confirmationLinkFailed={confirmationLinkFailed}
    returnTo={safeReturnTo}
    onAuthenticated={(flow) => window.location.assign(
      flow === "signup" ? safeSignupReturnTo : safeReturnTo,
    )} />;
}

export function EmailAuthScreen({ services, onAuthenticated, siteOrigin, recoveryReady = false,
  accountlessPreviewReady = false,
  signupReady = false, socialAuthProviders = { apple: false, google: false },
  returnTo = "/onboarding", introCompleted = false,
  initialMode = "intro", initialError = null, confirmationLinkFailed = false }: Props) {
  type Mode = EmailAuthMode;
  type FocusTarget = Mode | "status";
  const [mode, setMode] = useState<Mode>(() => {
    if (initialMode === "signin") return "signin";
    if (initialMode === "signup" && initialError) return "signup";
    if (introCompleted) return initialMode === "signup" ? "signup" : "welcome";
    return "intro";
  });
  const [introSlideIndex, setIntroSlideIndex] = useState(0);
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [confirmation, setConfirmation] = useState(false);
  const [confirmationResendRequested, setConfirmationResendRequested] = useState(false);
  const [recoveryRequested, setRecoveryRequested] = useState(false);
  const [busy, setBusy] = useState(false);
  const [pendingProvider, setPendingProvider] = useState<SocialAuthProvider | null>(null);
  const [error, setError] = useState<string | null>(initialError);
  const [errorField, setErrorField] = useState<"email" | "password" | null>(null);
  const introTitleRef = useRef<HTMLHeadingElement>(null);
  const welcomeTitleRef = useRef<HTMLHeadingElement>(null);
  const signupTitleRef = useRef<HTMLHeadingElement>(null);
  const signInTitleRef = useRef<HTMLHeadingElement>(null);
  const recoveryTitleRef = useRef<HTMLHeadingElement>(null);
  const statusTitleRef = useRef<HTMLHeadingElement>(null);
  const pendingFocus = useRef<FocusTarget | null>(null);
  const providerAvailabilityNote = [
    "Google and Apple are optional Cosign sign-in methods. They don’t open Gmail or Apple Mail.",
    !socialAuthProviders.apple ? "Apple sign-in isn’t connected yet." : null,
    !socialAuthProviders.google ? "Google sign-in isn’t connected yet." : null,
  ].filter(Boolean).join(" ");

  useEffect(() => {
    const target = resolveEmailAuthFocusTarget({
      mode, confirmation, recoveryRequested, requested: pendingFocus.current,
    });
    const heading = target === "intro" ? introTitleRef.current
      : target === "welcome" ? welcomeTitleRef.current
        : target === "signup" ? signupTitleRef.current
          : target === "signin" ? signInTitleRef.current
            : target === "recovery" ? recoveryTitleRef.current
              : statusTitleRef.current;
    heading?.focus({ preventScroll: true });
    pendingFocus.current = null;
  }, [introSlideIndex, mode, confirmation, recoveryRequested]);

  function advanceIntro() {
    if (introSlideIndex >= onboardingIntroSlides.length - 1) {
      completeIntro();
      return;
    }
    pendingFocus.current = "intro";
    setIntroSlideIndex((current) => Math.min(current + 1, onboardingIntroSlides.length - 1));
  }

  function goBackInIntro() {
    if (introSlideIndex <= 0) return;
    pendingFocus.current = "intro";
    setIntroSlideIndex((current) => Math.max(0, current - 1));
  }

  function completeIntro() {
    const secure = window.location.protocol === "https:" ? "; Secure" : "";
    document.cookie = `${ONBOARDING_INTRO_COOKIE_NAME}=1; Path=/; Max-Age=31536000; SameSite=Lax${secure}`;
    pendingFocus.current = initialMode === "signup" ? "signup" : "welcome";
    setMode(initialMode === "signup" ? "signup" : "welcome");
  }

  function signupConfirmationRedirectURL(): string | null {
    if (!siteOrigin) return null;
    const callback = new URL("/auth/callback", siteOrigin);
    if (returnTo === "/app/support" || returnTo === "/app/support?mode=bug") {
      callback.searchParams.set("next", returnTo);
    }
    return callback.toString();
  }

  async function resendConfirmationEmail() {
    if (busy) return;
    const address = email.trim();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)) {
      setError("Enter a valid email address.");
      setErrorField("email");
      return;
    }
    const redirectTo = signupConfirmationRedirectURL();
    if (!signupReady || !redirectTo) {
      setError("Email confirmation isn’t available yet.");
      return;
    }

    setBusy(true);
    setError(null);
    setErrorField(null);
    try {
      await services.resendSignupConfirmation(address, redirectTo);
      setEmail(address);
      setPassword("");
      setConfirmationResendRequested(true);
      setConfirmation(true);
      pendingFocus.current = "status";
    } catch {
      setError("We couldn’t send a new confirmation email. Check the address and try again.");
    } finally {
      setBusy(false);
    }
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
        pendingFocus.current = "status";
        setRecoveryRequested(true);
      } else if (mode === "signup") {
        const redirectTo = signupConfirmationRedirectURL();
        if (!signupReady || !redirectTo) throw new Error("Account creation is not available yet.");
        const outcome = await services.signUp(address, password, redirectTo);
        setPassword("");
        if (outcome.kind === "confirmation_required") {
          setConfirmationResendRequested(false);
          pendingFocus.current = "status";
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

  async function startProviderSignIn(provider: SocialAuthProvider) {
    if (busy || !socialAuthProviders[provider]) return;
    if (!siteOrigin) {
      setError("This sign-in option is not configured yet.");
      return;
    }
    setBusy(true);
    setPendingProvider(provider);
    setError(null);
    try {
      await services.socialSignIn(provider, siteOrigin, returnTo);
    } catch {
      setError(`We couldn’t start ${provider === "apple" ? "Apple" : "Google"} sign-in. Please try again.`);
      setBusy(false);
      setPendingProvider(null);
    }
  }

  function switchMode(next: Exclude<Mode, "intro">) {
    pendingFocus.current = next;
    setMode(next);
    setConfirmation(false);
    setConfirmationResendRequested(false);
    setRecoveryRequested(false);
    setError(null);
    setErrorField(null);
    setPassword("");
  }

  return (
    <main className={`email-auth${mode === "signup" && !signupReady ? " email-auth--signup-gated" : ""}`}
      aria-labelledby="email-auth-title">
      <div className="email-auth__inner">
        <div className={`email-auth__mark${mode === "intro" ? " email-auth__mark--intro" : ""}`}>
          <Image src="/cosign-icon.png" alt="Cosign" width={142} height={142} priority />
        </div>
        {recoveryRequested ? <>
          <h1 id="email-auth-title" ref={statusTitleRef} tabIndex={-1}>Check your email.</h1>
          <p className="email-auth__intro">If an account exists for {email.trim()}, a password reset link will arrive. It may take a few minutes.</p>
          <button className="email-auth__pill email-auth__pill--email" type="button"
            onClick={() => switchMode("signin")}>Return to sign in</button>
        </> : confirmation ? <>
          <h1 id="email-auth-title" ref={statusTitleRef} tabIndex={-1}>Check your email.</h1>
          <p className="email-auth__intro">{confirmationResendRequested
            ? `If ${email.trim()} still needs confirmation, a fresh link will arrive shortly. Check your spam folder, too.`
            : `Open the confirmation link sent to ${email.trim()}. Once confirmed, you can continue your Cosign setup.`}</p>
          <button className="email-auth__text-action" type="button" disabled={busy}
            onClick={() => void resendConfirmationEmail()}>
            {busy ? "Sending…" : "Resend confirmation email"}
          </button>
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
            {introSlideIndex < onboardingIntroSlides.length - 1 &&
              <button type="button" onClick={completeIntro}>Skip introduction</button>}
          </div>
          <button className="email-auth__pill email-auth__pill--email" type="button" onClick={advanceIntro}>
            {introSlideIndex === onboardingIntroSlides.length - 1 ? "Get started" : "Continue"}
          </button>
        </> : mode === "welcome" ? <>
          <h1 id="email-auth-title" ref={welcomeTitleRef} tabIndex={-1}>Get cosigned.</h1>
          <p className="email-auth__intro">One place to connect creator and brand work, from the first brief to the final result.</p>
          <div className="email-auth__actions">
            <button className="email-auth__pill email-auth__pill--apple" type="button"
              disabled={busy || !socialAuthProviders.apple}
              aria-describedby="email-auth-provider-note"
              onClick={() => void startProviderSignIn("apple")}>
              {pendingProvider === "apple" ? "Opening Apple sign-in…" : "Continue with Apple"}
            </button>
            <button className="email-auth__pill email-auth__pill--google" type="button"
              disabled={busy || !socialAuthProviders.google}
              aria-describedby="email-auth-provider-note"
              onClick={() => void startProviderSignIn("google")}>
              {pendingProvider === "google" ? "Opening Google sign-in…" : "Continue with Google"}
            </button>
            <button className="email-auth__pill email-auth__pill--email" type="button" disabled={busy}
              onClick={() => switchMode("signin")}>Continue with email</button>
            {error && <p className="email-auth__error" role="alert">{error}</p>}
            <p id="email-auth-provider-note" className="email-auth__provider-note">
              {providerAvailabilityNote}
            </p>
          </div>
          <button className="email-auth__text-action" type="button" disabled={busy}
            onClick={() => switchMode("signup")}>Create an account</button>
          {accountlessPreviewReady && <Link className="email-auth__demo-link" href="/demo">
            <span className="email-auth__demo-icon" aria-hidden="true">
              <img src="/cosign-icon.png" alt="" />
            </span>
            <span className="email-auth__demo-copy">
              <strong>Explore the app</strong>
              <small>Creator and Brand workspaces · no account needed</small>
            </span>
            <span className="email-auth__demo-arrow" aria-hidden="true">›</span>
          </Link>}
        </> : mode === "signup" && !signupReady ? <>
          <button className="email-auth__back" type="button" onClick={() => switchMode("welcome")}>← Back</button>
          <h1 id="email-auth-title" ref={signupTitleRef} tabIndex={-1}>Create your account.</h1>
          <p className="email-auth__intro">Use email to start your Creator or Brand setup.</p>
          <div className="email-auth__gate" role="status">
            <h2>New accounts aren’t available yet.</h2>
            <p>Cosign’s website address and confirmation-email flow still need to be set up before new accounts can be created. Existing members can still sign in on the website.</p>
            {error && <p className="email-auth__error" role="alert">{error}</p>}
          </div>
          {accountlessPreviewReady && <Link className="email-auth__demo-link" href="/demo">
            <span className="email-auth__demo-icon" aria-hidden="true">
              <img src="/cosign-icon.png" alt="" />
            </span>
            <span className="email-auth__demo-copy">
              <strong>Explore the app</strong>
              <small>Creator and Brand workspaces · no account needed</small>
            </span>
            <span className="email-auth__demo-arrow" aria-hidden="true">›</span>
          </Link>}
          <button className="email-auth__text-action" type="button" onClick={() => switchMode("signin")}>Already have an account? Sign in</button>
        </> : <>
          <button className="email-auth__back" type="button" disabled={busy} onClick={() => switchMode("welcome")}>← Back</button>
          <h1 id="email-auth-title"
            ref={mode === "signup" ? signupTitleRef
              : mode === "recovery" ? recoveryTitleRef : signInTitleRef}
            tabIndex={-1}>{mode === "signup" ? "Create your account."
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
          {mode === "signup" && signupReady && confirmationLinkFailed &&
            <button className="email-auth__text-action" type="button" disabled={busy}
              onClick={() => void resendConfirmationEmail()}>
              {busy ? "Sending…" : "Resend confirmation email"}
            </button>}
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
        <footer className="email-auth__legal">
          <p>Final policies are not published yet.</p>
          <nav aria-label="Policy and account status">
            <Link href="/terms">Terms status</Link>
            <Link href="/privacy">Privacy status</Link>
            <Link href="/community-guidelines">Community status</Link>
            <Link href="/account-deletion">Account deletion</Link>
          </nav>
        </footer>
      </div>
    </main>
  );
}
