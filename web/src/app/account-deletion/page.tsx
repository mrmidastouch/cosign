import Link from "next/link";
import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { createPublicMetadata } from "@/lib/public-seo";
import styles from "./page.module.css";
import publicStyles from "../public-pages.module.css";

export const metadata = createPublicMetadata(
  "Account deletion information | Cosign",
  "How to request a copy of your Cosign data or account deletion.",
  "/account-deletion",
);

export default function AccountDeletionPage() {
  return (
    <div className={publicStyles.site}>
      <SiteHeader />
      <main id="main-content" tabIndex={-1} className={`account-deletion ${styles.deletion}`} aria-labelledby="account-deletion-title">
        <h1 id="account-deletion-title">Your data, your account</h1>
        <div className="account-deletion__notice" role="note">
          <strong>Check the available options in Account &amp; data settings.</strong>
          <p>A confirmed deletion request is reviewed by staff first. Your account stays active, and you can cancel while the request is under review. No cancellation period or deletion date has been set.</p>
        </div>

        <p className={styles.policyCopy}>
          Signing out does not delete stored data. If account controls are unavailable, contact Support for help with your data request.
        </p>
        <div className={styles.policyLinks} aria-label="Account information links">
          <Link className="text-link" href="/auth?mode=signin&next=%2Fsettings%2Faccount">Open account data settings</Link>
          <Link className="text-link" href="/support">Contact Support</Link>
          <Link className="text-link" href="/privacy">Privacy information</Link>
        </div>
      </main>
      <SiteFooter />
    </div>
  );
}
