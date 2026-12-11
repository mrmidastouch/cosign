import Image from "next/image";
import Link from "next/link";
import { cache } from "react";
import { emailSignInReady, emailSignupReady } from "@/lib/onboarding-preview-gate";
import {
  emailSignupAvailableFromAuthSettings,
  resolvePublicPrimaryAction,
} from "@/lib/auth-availability.mjs";
import { getSupabaseConfig } from "@/lib/supabase/config";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { getPublicAuthState } from "@/lib/supabase/request-scope";

const links = [
  { href: "/campaigns", label: "Campaigns" },
  { href: "/creators", label: "Creators" },
  { href: "/brands", label: "Brands" },
  { href: "/how-it-works", label: "How it works" },
];

export const publicEmailSignupReady = cache(async (): Promise<boolean> => {
  const launchReady = emailSignupReady();
  if (!launchReady) return false;

  try {
    const { url, publishableKey } = getSupabaseConfig();
    const response = await fetch(`${url.replace(/\/+$/, "")}/auth/v1/settings`, {
      headers: { apikey: publishableKey },
      cache: "no-store",
      signal: AbortSignal.timeout(2500),
    });
    if (!response.ok) return false;
    return emailSignupAvailableFromAuthSettings(launchReady, await response.json());
  } catch {
    return false;
  }
});

const publicUserAuthenticated = cache(async (): Promise<boolean | null> => {
  try {
    const client = await createServerSupabaseClient();
    const auth = await getPublicAuthState(client);
    return auth.status === "unavailable" ? null : auth.status === "authenticated";
  } catch {
    return null;
  }
});

export async function SiteHeader() {
  const signInReady = emailSignInReady();
  const signedIn = await publicUserAuthenticated();
  const signupReady = signedIn === false && await publicEmailSignupReady();
  const navigation = <>
    {links.map(({ href, label }) => <Link key={href} href={href}>{label}</Link>)}
    {signedIn
      ? <Link className="site-nav__auth site-nav__auth--primary" href="/app">Open workspace</Link>
      : signedIn === false && <>
          {signInReady && <Link className="site-nav__auth" href="/auth?mode=signin">Sign in</Link>}
          {signupReady && <Link className="site-nav__auth site-nav__auth--primary" href="/auth?mode=signup">Create account</Link>}
        </>}
  </>;

  return (
    <>
      <a className="skip-link" href="#main-content">Skip to main content</a>
      <header className="site-header site-header--public"
        style={{ backdropFilter: "blur(34px) saturate(175%)" }}>
        <Link href="/" aria-label="Cosign home" className="wordmark-link">
          <Image
            src="/cosign-wordmark-aligned.png"
            alt="Cosign"
            width={2100}
            height={540}
            className="wordmark"
            priority
          />
        </Link>
        <nav className="site-nav" aria-label="Main navigation">
          {navigation}
        </nav>
        <details className="site-mobile-menu">
          <summary>Menu <span aria-hidden="true">☰</span></summary>
          <nav aria-label="Mobile navigation">{navigation}</nav>
        </details>
      </header>
    </>
  );
}

export function SiteFooter() {
  return (
    <footer className="site-footer site-footer--public">
      <span>Cosign</span>
      <nav aria-label="Footer navigation">
        <Link href="/privacy">Privacy</Link>
        <Link href="/terms">Terms</Link>
        <Link href="/community-guidelines">Community guidelines</Link>
        <Link href="/support">Support</Link>
      </nav>
    </footer>
  );
}

export async function PublicPrimaryAction({
  fallbackHref,
  fallbackLabel,
  signupRole,
  secondaryClassName,
}: {
  fallbackHref: string;
  fallbackLabel: string;
  signupRole?: "creator" | "brand";
  secondaryClassName?: string;
}) {
  const signedIn = await publicUserAuthenticated();
  const canStart = signedIn === false && await publicEmailSignupReady();
  const canSignIn = signedIn === false && emailSignInReady();
  const { href: destination, label } = resolvePublicPrimaryAction(
    canStart,
    canSignIn,
    fallbackHref,
    fallbackLabel,
    signupRole,
    signedIn === true,
  );
  return (
    <>
      <Link className="primary-link" href={destination}>{label}</Link>
      {secondaryClassName && destination !== fallbackHref && <Link className={secondaryClassName} href={fallbackHref}>
        {fallbackLabel} <span aria-hidden="true">→</span>
      </Link>}
    </>
  );
}
