import Link from "next/link";
import { createPublicMetadata } from "@/lib/public-seo";

export const metadata = createPublicMetadata(
  "Support | Cosign",
  "Join Cosign's Discord community for support.",
  "/support",
);

export default function SupportLandingPage() {
  return <main className="support-center support-center--system" aria-labelledby="support-landing-title">
    <p className="eyebrow">Help and support</p>
    <h1 id="support-landing-title">Join the Cosign Discord</h1>
    <p className="support-center__intro">
      Get help and connect with the Cosign community in Discord. This is a public community space, not a private account-support inbox.
    </p>
    <a className="support-primary" href="https://discord.gg/GXcPAjk84h"
      target="_blank" rel="noopener noreferrer">Open Cosign on Discord</a>
    <p className="support-center__privacy">
      Don’t post passwords, payment details, private messages, or confidential campaign information in public Discord channels.
    </p>
    <Link className="support-secondary" href="/">Back to Cosign</Link>
  </main>;
}
