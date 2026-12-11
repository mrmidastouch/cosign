"use client";

import Image from "next/image";
import Link from "next/link";
import { useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import { createBrowserSupabaseClient } from "@/lib/supabase/browser";
import {
  requestPasswordRecovery, resendSignupConfirmation, resolveEmailAuthReturnTo,
  signInWithEmail, signUpWithEmail,
  type EmailSignupOutcome,
} from "@/lib/supabase/email-auth";
import { resolveEmailAuthFocusTarget, type EmailAuthMode } from "@/lib/email-auth-focus";
import {
  resolveSocialAuthOrigin, startSocialAuth, type SocialAuthProvider,
} from "@/lib/supabase/social-auth";
import {
  emailAuthReturnToWithSection, passwordRecoveryCallbackUrl, resolveEmailSignupReturnTo,
} from "@/lib/supabase/email-auth-routing.mjs";

type EmailAuthServices = {
  signUp: (email: string, password: string, redirectTo: string, referralCode: string | null) => Promise<EmailSignupOutcome>;
  resendSignupConfirmation: (email: string, redirectTo: string) => Promise<void>;
  signIn: (email: string, password: string) => Promise<string>;
  recover: (email: string, redirectTo: string) => Promise<void>;
  socialSignIn: (provider: SocialAuthProvider, siteOrigin: string, returnTo: string,
    forceReauthentication?: boolean, referralCode?: string | null) => Promise<void>;
};

type SocialAuthProviders = Record<SocialAuthProvider, boolean>;

type Props = {
  services: EmailAuthServices;
  onAuthenticated: (flow: "signup" | "signin") => void;
  recoveryReady?: boolean;
  signupReady: boolean;
  socialAuthProviders?: SocialAuthProviders;
  siteOrigin: string | null;
  returnTo?: string;
  initialMode?: "intro" | "signin" | "signup";
  initialError?: string | null;
  initialProviderError?: string | null;
  reauthRequired?: boolean;
  confirmationLinkFailed?: boolean;
  referralCode?: string | null;
};

function GoogleMark() {
  return <svg className="email-auth__google-mark" viewBox="0 0 48 48" aria-hidden="true" focusable="false">
    <path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z" />
    <path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.47-4.76 7.16l7.72 5.99c4.5-4.18 7.08-10.36 7.08-17.62z" />
    <path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-3-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.96 0 20.35 0 24s.92 7.04 2.56 10.78l7.97-6.19z" />
    <path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.91-5.84l-7.72-5.99c-2.14 1.45-4.89 2.3-8.19 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z" />
  </svg>;
}

function signInFailureMessage(cause: unknown): string {
  if (cause instanceof Error) {
    const message = cause.message.toLowerCase();
    const status = "status" in cause && typeof cause.status === "number" ? cause.status : null;
    const code = "code" in cause && typeof cause.code === "string" ? cause.code.toLowerCase() : null;
    if (code === "invalid_credentials" || /invalid login credentials/.test(message)) {
      return "That email and password don’t match. Try again or reset your password.";
    }
    if (cause.name === "AuthRetryableFetchError" || cause instanceof TypeError
        || /failed to fetch|network request failed|load failed|networkerror/.test(message)) {
      return "Cosign sign-in is temporarily unreachable. Check your connection and try again.";
    }
    if (status === 429) return "Too many attempts. Wait a moment, then try again.";
    if (status !== null && status >= 500) {
      return "Sign-in is temporarily unavailable. Try again shortly.";
    }
  }
  return "We couldn’t sign you in. Check your details and try again.";
}

function socialSignInFailureMessage(provider: SocialAuthProvider, cause: unknown): string {
  const providerName = provider === "google" ? "Google" : "Apple";
  if (cause instanceof Error) {
    const message = cause.message.toLowerCase();
    const status = "status" in cause && typeof cause.status === "number" ? cause.status : null;
    const code = "code" in cause && typeof cause.code === "string" ? cause.code.toLowerCase() : null;
    if (cause.name === "AuthRetryableFetchError" || cause instanceof TypeError
        || /failed to fetch|network request failed|load failed|networkerror/.test(message)) {
      return `${providerName} sign-in is temporarily unreachable. Check your connection and try again.`;
    }
    if (status === 429) return "Too many sign-in attempts. Wait a moment, then try again.";
    if (status !== null && status >= 500) {
      return `${providerName} sign-in is temporarily unavailable. Try again shortly.`;
    }
    if (code === "provider_disabled" || /provider.{0,24}(disabled|not enabled)|unsupported provider/.test(message)) {
      return `${providerName} sign-in isn’t available right now. Use email sign-in instead.`;
    }
  }
  return `${providerName} sign-in didn’t start. Try again or use email sign-in.`;
}

export function ConnectedEmailAuth({ siteOrigin, signupReady = false, recoveryReady = false,
  socialAuthProviders = { apple: false, google: false },
  returnTo = "/onboarding", initialMode = "intro", initialError = null,
  initialProviderError = null,
  reauthRequired = false,
  confirmationLinkFailed = false, referralCode = null }: {
  siteOrigin: string | null;
  signupReady: boolean;
  socialAuthProviders?: SocialAuthProviders;
  recoveryReady?: boolean;
  returnTo?: string;
  introCompleted?: boolean;
  initialMode?: "intro" | "signin" | "signup";
  initialError?: string | null;
  initialProviderError?: string | null;
  reauthRequired?: boolean;
  confirmationLinkFailed?: boolean;
  referralCode?: string | null;
}) {
  const services = useMemo<EmailAuthServices>(() => {
    const client = createBrowserSupabaseClient();
    return {
      signUp: (email, password, redirectTo, code) => signUpWithEmail(client, email, password, redirectTo, siteOrigin, code),
      resendSignupConfirmation: (email, redirectTo) => resendSignupConfirmation(client, email, redirectTo, siteOrigin),
      signIn: (email, password) => signInWithEmail(client, email, password),
      recover: (email, redirectTo) => requestPasswordRecovery(client, email, redirectTo, siteOrigin),
      socialSignIn: (provider, origin, next, forceReauthentication, code) =>
        startSocialAuth(client, provider, origin, next, forceReauthentication, code),
    };
  }, [siteOrigin]);
  const safeReturnTo = resolveEmailAuthReturnTo(returnTo);
  const safeSignupReturnTo = resolveEmailSignupReturnTo(safeReturnTo);
  return <EmailAuthScreen services={services} siteOrigin={siteOrigin}
    signupReady={signupReady}
    recoveryReady={recoveryReady}
    socialAuthProviders={socialAuthProviders}
    initialMode={initialMode}
    initialError={initialError}
    initialProviderError={initialProviderError}
    reauthRequired={reauthRequired}
    confirmationLinkFailed={confirmationLinkFailed}
    referralCode={referralCode}
    returnTo={safeReturnTo}
    onAuthenticated={(flow) => window.location.assign(
      flow === "signup" ? safeSignupReturnTo
        : emailAuthReturnToWithSection(safeReturnTo, window.location.hash),
    )} />;
}

export function EmailAuthScreen({ services, onAuthenticated, siteOrigin, recoveryReady = false,
  signupReady = false, socialAuthProviders = { apple: false, google: false },
  returnTo = "/onboarding",
  initialMode = "intro", initialError = null, initialProviderError = null,
  reauthRequired = false,
  confirmationLinkFailed = false, referralCode = null }: Props) {
  type Mode = Exclude<EmailAuthMode, "intro" | "welcome">;
  type FocusTarget = Mode | "status";
  const [mode, setMode] = useState<Mode>(() => {
    if (initialMode === "signup" && initialError) return "signup";
    return initialMode === "signup" ? "signup" : "signin";
  });
  const [email, setEmail] = useState("");
  const [password, setPassword] = useState("");
  const [passwordConfirmation, setPasswordConfirmation] = useState("");
  const [confirmation, setConfirmation] = useState(false);
  const [confirmationResendRequested, setConfirmationResendRequested] = useState(false);
  const [recoveryRequested, setRecoveryRequested] = useState(false);
  const [busy, setBusy] = useState(false);
  const busyRef = useRef(false);
  const [pendingProvider, setPendingProvider] = useState<SocialAuthProvider | null>(null);
  const [error, setError] = useState<string | null>(initialError);
  const [providerError, setProviderError] = useState<string | null>(initialProviderError);
  const [errorField, setErrorField] = useState<"email" | "password" | "password-confirmation" | null>(null);
  const signupTitleRef = useRef<HTMLHeadingElement>(null);
  const signInTitleRef = useRef<HTMLHeadingElement>(null);
  const recoveryTitleRef = useRef<HTMLHeadingElement>(null);
  const statusTitleRef = useRef<HTMLHeadingElement>(null);
  const emailInputRef = useRef<HTMLInputElement>(null);
  const passwordInputRef = useRef<HTMLInputElement>(null);
  const passwordConfirmationInputRef = useRef<HTMLInputElement>(null);
  const pendingFocus = useRef<FocusTarget | null>(null);
  const availableSocialProviders = {
    apple: siteOrigin !== null && socialAuthProviders.apple,
    google: siteOrigin !== null && socialAuthProviders.google,
  };
  const hasSocialProviders = availableSocialProviders.apple || availableSocialProviders.google;
  const fieldErrorId = error && errorField === "email" ? "email-auth-email-error"
    : error && errorField === "password" ? "email-auth-password-error"
      : error && errorField === "password-confirmation" ? "email-auth-password-confirmation-error" : undefined;
  const formError = error && !errorField ? error : null;
  const passwordRecoveryAvailable = recoveryReady && siteOrigin !== null;

  useEffect(() => {
    const target = resolveEmailAuthFocusTarget({
      mode, confirmation, recoveryRequested, requested: pendingFocus.current,
    });
    const heading = target === "signup" ? signupTitleRef.current
      : target === "signin" ? signInTitleRef.current
        : target === "recovery" ? recoveryTitleRef.current
          : statusTitleRef.current;
    heading?.focus({ preventScroll: true });
    pendingFocus.current = null;
  }, [mode, confirmation, recoveryRequested]);

  function showFieldError(field: "email" | "password" | "password-confirmation", message: string) {
    setError(message);
    setErrorField(field);
    const input = field === "email" ? emailInputRef.current
      : field === "password" ? passwordInputRef.current : passwordConfirmationInputRef.current;
    input?.focus();
    input?.scrollIntoView({ block: "nearest" });
  }

  function signupConfirmationRedirectURL(): string | null {
    if (!siteOrigin) return null;
    const callback = new URL("/auth/callback", siteOrigin);
    const signupReturnTo = resolveEmailSignupReturnTo(returnTo);
    if (signupReturnTo !== "/onboarding") {
      callback.searchParams.set("next", signupReturnTo);
    }
    return callback.toString();
  }

  async function resendConfirmationEmail() {
    if (busyRef.current) return;
    const address = email.trim();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)) {
      showFieldError("email", "Enter a valid email address.");
      return;
    }
    const redirectTo = signupConfirmationRedirectURL();
    if (!signupReady || !redirectTo) {
      setError("Email confirmation isn’t available yet.");
      return;
    }

    busyRef.current = true;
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
      busyRef.current = false;
      setBusy(false);
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busyRef.current) return;
    const address = email.trim();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address)) {
      showFieldError("email", "Enter a valid email address.");
      return;
    }
    if (mode === "signup" && password.length < 8) {
      showFieldError("password", "Use a password with at least 8 characters.");
      return;
    }
    if (mode === "signup" && password !== passwordConfirmation) {
      showFieldError("password-confirmation", "Those passwords don’t match.");
      return;
    }
    if (mode !== "recovery" && !password) {
      showFieldError("password", "Enter your password.");
      return;
    }

    busyRef.current = true;
    setBusy(true);
    setError(null);
    setProviderError(null);
    setErrorField(null);
    try {
      if (mode === "recovery") {
        if (!passwordRecoveryAvailable || !siteOrigin) throw new Error("Password recovery is unavailable.");
        const callbackOrigin = resolveSocialAuthOrigin(siteOrigin, window.location.origin,
          process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV);
        const redirectTo = passwordRecoveryCallbackUrl(callbackOrigin,
          emailAuthReturnToWithSection(returnTo, window.location.hash));
        await services.recover(address, redirectTo);
        setPassword("");
        pendingFocus.current = "status";
        setRecoveryRequested(true);
      } else if (mode === "signup") {
        const redirectTo = signupConfirmationRedirectURL();
        if (!signupReady || !redirectTo) throw new Error("Account creation is not available yet.");
        const outcome = await services.signUp(address, password, redirectTo, referralCode);
        setPassword("");
        setPasswordConfirmation("");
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
          : signInFailureMessage(cause));
      setErrorField(null);
    } finally {
      busyRef.current = false;
      setBusy(false);
    }
  }

  async function startProviderSignIn(provider: SocialAuthProvider) {
    if (busyRef.current || !availableSocialProviders[provider] || !siteOrigin) return;
    busyRef.current = true;
    setBusy(true);
    setPendingProvider(provider);
    setError(null);
    setProviderError(null);
    setErrorField(null);
    try {
      const callbackOrigin = resolveSocialAuthOrigin(
        siteOrigin,
        window.location.origin,
        process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
      );
      const destination = emailAuthReturnToWithSection(returnTo, window.location.hash);
      await services.socialSignIn(provider, callbackOrigin, destination, reauthRequired, referralCode);
    } catch (cause) {
      setProviderError(socialSignInFailureMessage(provider, cause));
      busyRef.current = false;
      setBusy(false);
      setPendingProvider(null);
    }
  }

  function socialProviderButtons() {
    return <>
      {availableSocialProviders.apple && <button className="email-auth__pill email-auth__pill--apple" type="button"
        disabled={busy}
        onClick={() => void startProviderSignIn("apple")}>
        {pendingProvider === "apple" ? "Connecting to Apple…" : "Continue with Apple"}
      </button>}
      {availableSocialProviders.google && <button className="email-auth__pill email-auth__pill--google" type="button"
        disabled={busy}
        onClick={() => void startProviderSignIn("google")}>
        <GoogleMark />
        <span className="email-auth__provider-label">
          {pendingProvider === "google" ? "Connecting to Google…" : "Continue with Google"}
        </span>
      </button>}
    </>;
  }

  function switchMode(next: Mode) {
    if (busyRef.current) return;
    pendingFocus.current = next;
    setMode(next);
    setConfirmation(false);
    setConfirmationResendRequested(false);
    setRecoveryRequested(false);
    setError(null);
    setProviderError(null);
    setErrorField(null);
    setPassword("");
    setPasswordConfirmation("");
  }

  return (
    <main className={`email-auth email-auth--dark${mode === "signup" && !signupReady ? " email-auth--signup-gated" : ""}`}
      aria-labelledby="email-auth-title">
      <div className="email-auth__inner">
        <div className="email-auth__mark">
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
          {error && <p className="email-auth__error" role="alert">{error}</p>}
          <button className="email-auth__text-action" type="button" disabled={busy}
            onClick={() => void resendConfirmationEmail()}>
            {busy ? "Sending…" : "Resend confirmation email"}
          </button>
          <button className="email-auth__text-action" type="button" disabled={busy}
            onClick={() => switchMode("signup")}>Use a different email</button>
          <button className="email-auth__pill email-auth__pill--email" type="button" disabled={busy}
            onClick={() => switchMode("signin")}>Sign in after confirming</button>
        </> : mode === "signup" && !signupReady ? <>
          <button className="email-auth__back" type="button" onClick={() => switchMode("signin")}>← Sign in</button>
          <h1 id="email-auth-title" ref={signupTitleRef} tabIndex={-1}>Create account</h1>
          <p className="email-auth__intro">Use email to create a Cosign account.</p>
          <div className="email-auth__gate" role="status">
            <h2>Account creation isn’t available yet.</h2>
            <p>You can still sign in with an existing account.</p>
            {error && <p className="email-auth__error" role="alert">{error}</p>}
          </div>
          <button className="email-auth__text-action" type="button" onClick={() => switchMode("signin")}>Already have an account? Sign in</button>
        </> : <>
          {mode !== "signin" && <button className="email-auth__back" type="button" disabled={busy}
            onClick={() => switchMode("signin")}>← Sign in</button>}
          <h1 id="email-auth-title"
            ref={mode === "signup" ? signupTitleRef
              : mode === "recovery" ? recoveryTitleRef : signInTitleRef}
            tabIndex={-1}>{mode === "signup" ? "Create account"
            : mode === "recovery" ? "Reset password" : "Sign in"}</h1>
          {mode !== "signin" && <p className="email-auth__intro">{mode === "signup"
            ? "Use email to create a Cosign account."
            : "Enter your account email to request a reset link."}</p>}
          {mode === "signin" && reauthRequired && <p className="email-auth__intro" role="status">
            Sign in again to confirm your account request.
          </p>}
          <form className="email-auth__form" onSubmit={submit} noValidate aria-busy={busy}>
            <label htmlFor="email-auth-email">Email address</label>
            <input ref={emailInputRef} id="email-auth-email" type="email" inputMode="email" autoComplete="email" autoCapitalize="none"
              autoCorrect="off" spellCheck={false} required value={email} disabled={busy}
              aria-invalid={errorField === "email" && error ? true : undefined}
              aria-describedby={errorField === "email" ? fieldErrorId : undefined}
              onChange={(event) => { setEmail(event.target.value); setError(null); setProviderError(null); setErrorField(null); }} />
            {errorField === "email" && error && <p id="email-auth-email-error" className="email-auth__error email-auth__field-error" role="alert">{error}</p>}
            {mode !== "recovery" && <>
              <label htmlFor="email-auth-password">Password</label>
              <input ref={passwordInputRef} id="email-auth-password" type="password"
                autoComplete={mode === "signup" ? "new-password" : "current-password"}
                required value={password} disabled={busy}
                aria-invalid={errorField === "password" && error ? true : undefined}
                aria-describedby={errorField === "password" ? fieldErrorId : undefined}
                onChange={(event) => { setPassword(event.target.value); setError(null); setProviderError(null); setErrorField(null); }} />
              {mode === "signup" && <>
                <label htmlFor="email-auth-password-confirmation">Confirm password</label>
                <input ref={passwordConfirmationInputRef} id="email-auth-password-confirmation" type="password"
                  autoComplete="new-password" required value={passwordConfirmation} disabled={busy}
                  aria-invalid={errorField === "password-confirmation" && error ? true : undefined}
                  aria-describedby={errorField === "password-confirmation" ? fieldErrorId : undefined}
                  onChange={(event) => { setPasswordConfirmation(event.target.value); setError(null); setProviderError(null); setErrorField(null); }} />
                {errorField === "password-confirmation" && error && <p id="email-auth-password-confirmation-error" className="email-auth__error email-auth__field-error" role="alert">{error}</p>}
              </>}
            </>}
            {errorField === "password" && error && <p id="email-auth-password-error" className="email-auth__error email-auth__field-error" role="alert">{error}</p>}
            {formError && <p id="email-auth-error" className="email-auth__error email-auth__form-error" role="alert">{formError}</p>}
            <button className="email-auth__pill email-auth__pill--email" type="submit" disabled={busy || (mode === "signup" && !signupReady)}>
              {busy ? "Please wait…" : mode === "signup" ? "Create account"
                : mode === "recovery" ? "Send reset link" : "Sign in"}
            </button>
          </form>
          {(mode === "signin" || mode === "signup") && <>
            {hasSocialProviders && <p className="email-auth__divider" aria-hidden="true">
              {mode === "signup" ? "or create with" : "or continue with"}
            </p>}
            {(hasSocialProviders || providerError) && <div className="email-auth__social-actions">
              {socialProviderButtons()}
              {providerError && <p className="email-auth__error email-auth__provider-error" role="alert">{providerError}</p>}
            </div>}
          </>}
          {mode === "signup" && signupReady && confirmationLinkFailed &&
            <button className="email-auth__text-action" type="button" disabled={busy}
              onClick={() => void resendConfirmationEmail()}>
              {busy ? "Sending…" : "Resend confirmation email"}
            </button>}
          {mode === "signin" && passwordRecoveryAvailable &&
            <button className="email-auth__text-action" type="button" disabled={busy}
              onClick={() => switchMode("recovery")}>Forgot password?</button>}
          {mode === "signup" && <button className="email-auth__text-action" type="button" disabled={busy}
            onClick={() => switchMode("signin")}>Already have an account? Sign in</button>}
          {mode === "signin" && signupReady && <button className="email-auth__text-action" type="button" disabled={busy}
            onClick={() => switchMode("signup")}>Create an account</button>}
        </>}
        <footer className="email-auth__legal">
          <nav aria-label="Policies and account">
            <Link href="/terms">Terms</Link>
            <Link href="/privacy">Privacy</Link>
            <Link href="/community-guidelines">Community</Link>
          </nav>
        </footer>
      </div>
    </main>
  );
}
