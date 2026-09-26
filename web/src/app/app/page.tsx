import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { SignOutControl } from "@/components/auth/sign-out-control";
import {
  brandDeskPreviewReady, creatorDeskPreviewReady, onboardingPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadOwnedSignupIdentities } from "@/lib/supabase/onboarding";
import { loadBrandOnboardingResume, loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

function AccountAccessStatus({ title, detail }: { title: string; detail: string }) {
  return <>
    <SiteHeader />
    <main id="main-content" tabIndex={-1} className="public-status" aria-labelledby="account-status-title">
      <p className="eyebrow">Your Cosign account</p>
      <h1 id="account-status-title">{title}</h1>
      <div className="public-status__notice" role="status">
        <strong>{detail}</strong>
        <p>Your account is shared between the website and the iOS app.</p>
      </div>
      <section aria-labelledby="account-status-next">
        <h2 id="account-status-next">What happens next</h2>
        <p>When the remaining setup screens are enabled, sign in with this same email to continue. Your saved account information stays with your Cosign account.</p>
      </section>
      <SignOutControl destination="/" placement="inline" />
    </main>
    <SiteFooter />
  </>;
}

export default async function WorkspaceEntryPage() {
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/auth?mode=signin");

  const identities = await loadOwnedSignupIdentities(client);
  const onboardingReady = onboardingPreviewReady();
  if (identities.creator && identities.brands.length === 0) {
    const resume = await loadCreatorOnboardingResume(client);
    if (resume.kind === "creator_ready" && creatorDeskPreviewReady()) redirect("/app/creator/desk");
    if (onboardingReady) redirect("/onboarding");
    return <AccountAccessStatus
      title={resume.kind === "creator_ready" ? "Your Creator setup is complete." : "Your Creator setup is saved."}
      detail={resume.kind === "creator_ready"
        ? "The Creator workspace is not open in this website preview yet. Your completed profile remains on your account."
        : "Your setup will resume at the saved step after the onboarding screens are enabled."}
    />;
  }
  if (!identities.creator && identities.brands.length > 0) {
    if (identities.brands.length > 1) {
      if (brandDeskPreviewReady()) redirect("/app/brand/desk");
      if (onboardingReady) redirect("/onboarding");
      return <AccountAccessStatus
        title="Your Brand workspaces are saved."
        detail={`This account has ${identities.brands.length} Brand workspaces. Their saved setup can be resumed once onboarding is enabled.`}
      />;
    }
    const resume = await loadBrandOnboardingResume(client);
    if (resume.kind === "brand_ready" && brandDeskPreviewReady()) redirect("/app/brand/desk");
    if (onboardingReady) redirect("/onboarding");
    return <AccountAccessStatus
      title={resume.kind === "brand_ready" ? "Your Brand setup is complete." : "Your Brand setup is saved."}
      detail={resume.kind === "brand_ready"
        ? "The Brand workspace is not open in this website preview yet. Your completed setup remains on your account."
        : "Your setup will resume at the saved step after the onboarding screens are enabled."}
    />;
  }

  // Dual-role and new accounts use the existing role route once its account
  // acceptance gate is open. Until then, keep users on a clear signed-in page.
  if (onboardingReady) redirect("/onboarding");
  return <AccountAccessStatus
    title={identities.creator ? "Your Cosign account is ready." : "You’re signed in."}
    detail={identities.creator
      ? "Your Creator and Brand identities are saved on this account. Continue setup when onboarding is enabled."
      : "Account setup is not open in this preview yet. You can still sign in on the website and iOS app with the same account."}
  />;
}
