import Image from "next/image";
import Link from "next/link";

const links = [
  { href: "/creators", label: "Creators" },
  { href: "/brands", label: "Brands" },
  { href: "/how-it-works", label: "How it works" },
];

export function SiteHeader() {
  return (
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
      </nav>
    </header>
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
      </nav>
    </footer>
  );
}
