import type { Metadata } from "next";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { ConnectedEmailAuth } from "@/components/auth/email-auth-screen";
import { PublicStatusPage } from "@/components/public-status-page";
import { ONBOARDING_INTRO_COOKIE_NAME } from "@/lib/onboarding-intro";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import {
  emailAuthPreviewReady, emailSignInReady, passwordRecoveryPreviewReady,
  socialAuthPreviewReady, supportTicketsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { getOptionalSiteOrigin } from "@/lib/site-origin";
import { resolveEmailAuthReturnTo } from "@/lib/supabase/email-auth";
import { emailAuthCallbackErrorMessage } from "@/lib/supabase/email-auth-routing.mjs";
import { accountlessDemoPreviewReady } from "@/lib/accountless-demo-preview";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ next?: string; mode?: string; error?: string }> };

export default async function EmailAuthPage({ searchParams }: PageProps) {
  const query = await searchParams;
  const accountlessPreviewReady = accountlessDemoPreviewReady();
  if (!emailSignInReady()) {
    return <PublicStatusPage title="Account access" intro="Sign-in and sign-up aren’t connected in this website preview yet." sections={[
      ...(accountlessPreviewReady ? [{ heading: "Product preview", body: "You can explore the read-only Creator and Brand workspaces without an account. Example content is labeled; nothing is saved or sent." }] : []),
      { heading: "Shared account", body: "Once account access is configured, the same Cosign account will work on the website and iOS app." },
    ]} />;
  }
  let siteOrigin: string | null = null;
  try {
    siteOrigin = getOptionalSiteOrigin();
  } catch {
    // Invalid origins keep signup and social callbacks unavailable while
    // preserving existing-account sign-in.
  }
  const signupReady = emailAuthPreviewReady() && siteOrigin !== null;
  const socialAuthProviders = {
    apple: socialAuthPreviewReady("apple"),
    google: socialAuthPreviewReady("google"),
  };
  const initialMode = query.mode === "signin" ? "signin"
    : query.mode === "signup" ? "signup" : "intro";
  const initialError = query.error === "social_sign_in_failed"
    ? "Sign-in didn’t finish. Try again when you’re ready."
    : emailAuthCallbackErrorMessage(query.error);
  const defaultReturnTo = initialMode === "signin" ? "/app" : "/onboarding";
  const requestedReturnTo = resolveEmailAuthReturnTo(query.next, defaultReturnTo);
  const returnTo = (requestedReturnTo === "/app/support" || requestedReturnTo === "/app/support?mode=bug")
      && !supportTicketsPreviewReady() ? "/app" : requestedReturnTo;

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (!error && data.user) redirect(returnTo);
  const introCompleted = (await cookies()).get(ONBOARDING_INTRO_COOKIE_NAME)?.value === "1";

  return <ConnectedEmailAuth siteOrigin={siteOrigin}
    accountlessPreviewReady={accountlessPreviewReady}
    signupReady={signupReady}
    socialAuthProviders={socialAuthProviders}
    initialMode={initialMode}
    initialError={initialError}
    confirmationLinkFailed={query.error === "email_confirmation_link_failed"}
    introCompleted={introCompleted}
    recoveryReady={passwordRecoveryPreviewReady()} returnTo={returnTo} />;
}
