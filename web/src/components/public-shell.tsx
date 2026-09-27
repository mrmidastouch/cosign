import Image from "next/image";
import Link from "next/link";
import { emailAuthPreviewReady } from "@/lib/onboarding-preview-gate";

const links = [
  { href: "/creators", label: "Creators" },
  { href: "/brands", label: "Brands" },
  { href: "/how-it-works", label: "How it works" },
  { href: "/demo", label: "Product demo" },
];

export function SiteHeader() {
  return (
    <>
      <a className="skip-link" href="#main-content">Skip to main content</a>
      <header className="site-header">
        <Link href="/" aria-label="Cosign home" className="wordmark-link">
          <Image
            src="/cosign-wordmark.png"
            alt="Cosign"
            width={2100}
            height={540}
            className="wordmark"
            priority
          />
        </Link>
        <nav className="site-nav" aria-label="Main navigation">
          {links.map(({ href, label }) => (
            <Link key={href} href={href}>{label}</Link>
          ))}
          <Link className="site-nav__auth" href="/auth?mode=signin">Sign in</Link>
          <Link className="site-nav__auth site-nav__auth--primary" href="/auth?mode=signup">Create account</Link>
        </nav>
      </header>
    </>
  );
}

export function SiteFooter() {
  return (
    <footer className="site-footer">
      <span>Cosign · Product development is in progress.</span>
      <nav aria-label="Footer navigation">
        {links.map(({ href, label }) => (
          <Link key={href} href={href}>{label}</Link>
        ))}
        <Link href="/privacy">Privacy</Link>
        <Link href="/terms">Terms</Link>
        <Link href="/community-guidelines">Community guidelines</Link>
        <Link href="/support">Support</Link>
        <Link href="/account-deletion">Account deletion</Link>
      </nav>
    </footer>
  );
}

export function PublicPrimaryAction({
  fallbackHref,
  fallbackLabel,
}: {
  fallbackHref: string;
  fallbackLabel: string;
}) {
  const canStart = emailAuthPreviewReady();
  return (
    <Link className="primary-link" href={canStart ? "/auth?mode=signup" : fallbackHref}>
      {canStart ? "Get started" : fallbackLabel}
    </Link>
  );
}
