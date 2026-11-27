import type { Metadata } from "next";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { ConnectedEmailAuth } from "@/components/auth/email-auth-screen";
import { PublicStatusPage } from "@/components/public-status-page";
import { ONBOARDING_INTRO_COOKIE_NAME } from "@/lib/onboarding-intro";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import {
  emailSignInReady, emailSignupReady, passwordRecoveryReady,
  socialAuthReady, supportTicketsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { getOptionalSiteOrigin } from "@/lib/site-origin";
import { resolveEmailAuthReturnTo } from "@/lib/supabase/email-auth";
import {
  emailAuthCallbackErrorMessage, isSupportSignupReturnPath, onboardingRoleReturnTo,
} from "@/lib/supabase/email-auth-routing.mjs";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ next?: string; mode?: string; error?: string; role?: string; reauth?: string; ref?: string }> };

export default async function EmailAuthPage({ searchParams }: PageProps) {
  const query = await searchParams;
  if (!emailSignInReady()) {
    return <PublicStatusPage title="Account access" intro="Sign-in and account creation aren’t available yet." sections={[]} />;
  }
  let siteOrigin: string | null = null;
  try {
    siteOrigin = getOptionalSiteOrigin();
  } catch {
    // Invalid origins keep signup and social callbacks unavailable while
    // preserving existing-account sign-in.
  }
  const signupReady = emailSignupReady() && siteOrigin !== null;
  const socialAuthProviders = {
    apple: socialAuthReady("apple"),
    google: socialAuthReady("google"),
  };
  const initialMode = query.mode === "signin" ? "signin"
    : query.mode === "signup" ? "signup" : "intro";
  const initialProviderError = query.error === "social_sign_in_failed"
    ? "Sign-in didn’t finish. Try again when you’re ready."
    : null;
  const initialError = emailAuthCallbackErrorMessage(query.error);
  const defaultReturnTo = initialMode === "signin" ? "/app" : "/onboarding";
  const signupRoleReturnTo = initialMode === "signup" ? onboardingRoleReturnTo(query.role) : null;
  const requestedReturnTo = resolveEmailAuthReturnTo(
    query.next ?? signupRoleReturnTo ?? undefined, defaultReturnTo,
  );
  const returnTo = isSupportSignupReturnPath(requestedReturnTo)
      && !supportTicketsPreviewReady() ? "/app" : requestedReturnTo;
  const reauthRequired = query.reauth === "1";
  const referralCode = query.ref && /^[A-Z0-9]{10}$/i.test(query.ref)
    ? query.ref.toUpperCase() : null;

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (!error && data.user && !reauthRequired && !initialError && !initialProviderError) redirect(returnTo);
  const introCompleted = (await cookies()).get(ONBOARDING_INTRO_COOKIE_NAME)?.value === "1";

  return <ConnectedEmailAuth siteOrigin={siteOrigin}
    signupReady={signupReady}
    socialAuthProviders={socialAuthProviders}
    initialMode={initialMode}
    initialError={initialError}
    initialProviderError={initialProviderError}
    reauthRequired={reauthRequired}
    confirmationLinkFailed={query.error === "email_confirmation_link_failed"}
    introCompleted={introCompleted}
    recoveryReady={passwordRecoveryReady()} returnTo={returnTo} referralCode={referralCode} />;
}
