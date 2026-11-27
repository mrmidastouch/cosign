import type { Metadata } from "next";
import { BrandWorkEmailVerification } from "@/components/onboarding/brand-work-email-verification";
import { brandWorkEmailVerificationPreviewReady } from "@/lib/onboarding-preview-gate";
import Link from "next/link";
import styles from "@/components/onboarding/brand-work-email-verification-page.module.css";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Verify Brand work email | Cosign",
  robots: { index: false, follow: false },
  referrer: "no-referrer",
};

export default function VerifyBrandWorkEmailPage() {
  if (!brandWorkEmailVerificationPreviewReady()) {
    return <main className={styles.shell}>
      <section className={styles.card}>
        <h1>Verification is unavailable</h1>
        <p className={styles.description}>Brand work-email verification is not enabled in this environment. Your saved setup is unchanged.</p>
        <Link className={styles.secondary} href="/onboarding">Return to Brand setup</Link>
      </section>
    </main>;
  }
  return <BrandWorkEmailVerification />;
}
