import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { SignOutControl } from "@/components/auth/sign-out-control";
import {
  brandDeskPreviewReady, creatorDeskPreviewReady, onboardingPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import { loadBrandOnboardingResume, loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

function AccountAccessStatus({ title, detail, support = false, appearance }: {
  title: string; detail: string; support?: boolean; appearance: "light" | "dark" | "system";
}) {
  return <div className={`account-access-shell account-access-shell--${appearance}`}>
    <SiteHeader />
    <main id="main-content" tabIndex={-1} className="public-status" aria-labelledby="account-status-title">
      <p className="eyebrow">Your Cosign account</p>
      <h1 id="account-status-title">{title}</h1>
      <div className="public-status__notice" role="status">
        <strong>{detail}</strong>
        <p>iOS sign-in isn’t connected in this preview yet. Your account and saved setup remain available on the website.</p>
        {support && <p><a href="https://discord.gg/GXcPAjk84h" target="_blank" rel="noreferrer">Contact Cosign support on Discord</a></p>}
      </div>
      <section aria-labelledby="account-status-next">
        <h2 id="account-status-next">What happens next</h2>
        <p>When iOS account access is enabled, you’ll be able to use this same email there. Your saved Cosign information stays with your account.</p>
      </section>
      <SignOutControl destination="/" placement="inline" />
    </main>
    <SiteFooter />
  </div>;
}

export default async function WorkspaceEntryPage() {
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) await redirectToSignIn();

  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  const identities = await loadAccountSignupIdentities(client);
  const onboardingReady = onboardingPreviewReady();
  if (identities.role === "conflict") {
    return <AccountAccessStatus
      title="We need to review your account access."
      detail="This account has conflicting Creator, Brand, or Staff assignments. These roles are separate, so contact support to restore the correct access."
      appearance={appearance}
      support
    />;
  }
  if (identities.role === "staff") redirect("/app/creator/desk");
  if (identities.role === "creator" && identities.creator) {
    const resume = await loadCreatorOnboardingResume(client);
    if (resume.kind === "creator_ready" && creatorDeskPreviewReady()) redirect("/app/creator/desk");
    if (onboardingReady) redirect("/onboarding");
    return <AccountAccessStatus
      title={resume.kind === "creator_ready" ? "Your Creator setup is complete." : "Your Creator setup is saved."}
      detail={resume.kind === "creator_ready"
        ? "The Creator workspace is not open in this website preview yet. Your completed profile remains on your account."
        : "Your setup will resume at the saved step after the onboarding screens are enabled."}
      appearance={appearance}
    />;
  }
  if (identities.role === "brand" && identities.brands.length > 0) {
    if (identities.brands.length > 1) {
      if (brandDeskPreviewReady()) redirect("/app/brand/desk");
      if (onboardingReady) redirect("/onboarding");
      return <AccountAccessStatus
        title="Your Brand workspaces are saved."
        detail={`This account has ${identities.brands.length} Brand workspaces. Their saved setup can be resumed once onboarding is enabled.`}
        appearance={appearance}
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
      appearance={appearance}
    />;
  }

  // New accounts use the role route once its account acceptance gate is open.
  if (onboardingReady) redirect("/onboarding");
  return <AccountAccessStatus
    title={identities.role === "brand" ? "Your Brand account is signed in." : "You’re signed in."}
    detail={identities.role === "brand"
      ? "No owned Brand workspace is available in this website preview. Contact support if you expected to see one."
      : "Account setup is not open in this preview yet. You’re signed in to the website."}
    appearance={appearance}
  />;
}
