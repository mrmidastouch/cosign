import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { SiteFooter, SiteHeader } from "@/components/public-shell";
import { SignOutControl } from "@/components/auth/sign-out-control";
import {
  brandDeskPreviewReady, creatorDeskPreviewReady, onboardingPreviewReady, partnerWorkspaceReady,
} from "@/lib/onboarding-preview-gate";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import { loadBrandOnboardingResume, loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import { hasCurrentPartnerAccount } from "@/lib/supabase/partner-workspace";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

function AccountAccessStatus({ title, detail, support = false, retry = false, appearance }: {
  title: string; detail: string; support?: boolean; retry?: boolean; appearance: "light" | "dark" | "system";
}) {
  return <div className={`account-access-shell account-access-shell--${appearance}`}>
    <SiteHeader />
    <main id="main-content" tabIndex={-1} className="public-status" aria-labelledby="account-status-title">
      <h1 id="account-status-title">{title}</h1>
      <div className="public-status__notice" role="status">
        <strong>{detail}</strong>
        {retry && <p><a href="/app">Try again</a></p>}
        {support && <p><a href="https://discord.gg/GXcPAjk84h" target="_blank" rel="noopener noreferrer" aria-label="Open Cosign support on Discord in a new tab">Get support ↗</a></p>}
      </div>
      <SignOutControl destination="/" placement="inline" />
    </main>
    <SiteFooter />
  </div>;
}

export default async function WorkspaceEntryPage() {
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) await redirectToSignIn();

  const [savedAppearance, identities] = await Promise.all([
    loadAppearance(client).catch(() => null),
    loadAccountSignupIdentities(client).catch(() => null),
  ]);
  const appearance = savedAppearance ?? "system";
  const retryStatus = <AccountAccessStatus title="Your workspace couldn’t load"
    detail="Try again to check your current account and saved setup."
    appearance={appearance} retry/>;
  if (!identities) return retryStatus;
  const onboardingReady = onboardingPreviewReady();
  if (identities.role === "conflict") {
    return <AccountAccessStatus
      title="Account access needs review."
      detail="Creator, Brand, or Staff records conflict."
      appearance={appearance}
      support
    />;
  }
  if (identities.role === "staff") redirect("/app/creator/desk");
  if (identities.role === "creator" && identities.creator) {
    const resume = await loadCreatorOnboardingResume(client).catch(() => null);
    if (!resume) return retryStatus;
    if (resume.kind === "creator_ready" && creatorDeskPreviewReady()) redirect("/app/creator/desk");
    if (resume.kind === "creator_draft" && creatorDeskPreviewReady()) redirect("/app/creator/desk");
    if (onboardingReady) redirect("/onboarding");
    return <AccountAccessStatus
      title={resume.kind === "creator_ready" ? "Creator setup complete." : "Creator setup saved."}
      detail={resume.kind === "creator_ready"
        ? "Your workspace isn’t available yet."
        : "Onboarding can’t resume yet."}
      appearance={appearance}
    />;
  }
  if (identities.role === "brand" && identities.brands.length > 0) {
    if (brandDeskPreviewReady()) redirect("/app/brand/desk");
    if (onboardingReady) redirect("/onboarding");
    if (identities.brands.length > 1) {
      return <AccountAccessStatus
        title="Brand workspaces saved."
        detail={`${identities.brands.length} workspaces · access unavailable.`}
        appearance={appearance}
      />;
    }
    const resume = await loadBrandOnboardingResume(client).catch(() => null);
    if (!resume) return retryStatus;
    return <AccountAccessStatus
      title={resume.kind === "brand_ready" ? "Brand setup complete." : "Brand setup saved."}
      detail={resume.kind === "brand_ready"
        ? "Brand workspace access isn’t available yet."
        : "Onboarding can’t resume yet."}
      appearance={appearance}
    />;
  }

  if (identities.role === "unassigned") {
    const partner = await hasCurrentPartnerAccount(client).catch(() => null);
    if (partner === null) return retryStatus;
    if (partner) {
      if (partnerWorkspaceReady()) redirect("/app/partner");
      return <AccountAccessStatus title="Partner account signed in."
        detail="Your Partner workspace isn’t available here yet." appearance={appearance}/>;
    }
  }

  // New accounts use the role route once its account acceptance gate is open.
  if (onboardingReady) redirect("/onboarding");
  return <AccountAccessStatus
    title={identities.role === "brand" ? "Brand account signed in." : "You’re signed in."}
    detail={identities.role === "brand"
      ? "No Brand workspace is linked."
      : "Account setup isn’t available yet."}
    support={identities.role === "brand"}
    appearance={appearance}
  />;
}
