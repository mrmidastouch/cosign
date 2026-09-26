import type { Metadata } from "next";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { ConnectedEmailAuth } from "@/components/auth/email-auth-screen";
import { PublicStatusPage } from "@/components/public-status-page";
import { ONBOARDING_INTRO_COOKIE_NAME } from "@/lib/onboarding-intro";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import {
  emailAuthPreviewReady, emailSignInReady, passwordRecoveryPreviewReady, supportTicketsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { getOptionalSiteOrigin } from "@/lib/site-origin";
import { resolveEmailAuthReturnTo } from "@/lib/supabase/email-auth";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ next?: string; mode?: string }> };

export default async function EmailAuthPage({ searchParams }: PageProps) {
  const query = await searchParams;
  if (!emailSignInReady()) {
    return <PublicStatusPage title="Account access" intro="Cosign account access is not connected in this website preview." sections={[
      { heading: "Try again later", body: "Once the shared account connection is available, you can sign in here with the same Cosign account used by the app." },
    ]} />;
  }
  const signupReady = emailAuthPreviewReady();
  const initialMode = query.mode === "signin" ? "signin" : "intro";
  const defaultReturnTo = initialMode === "signin" ? "/app" : "/onboarding";
  const requestedReturnTo = resolveEmailAuthReturnTo(query.next, defaultReturnTo);
  const returnTo = (requestedReturnTo === "/app/support" || requestedReturnTo === "/app/support?mode=bug")
      && !supportTicketsPreviewReady() ? "/app" : requestedReturnTo;

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (!error && data.user) redirect(returnTo);
  const introCompleted = (await cookies()).get(ONBOARDING_INTRO_COOKIE_NAME)?.value === "1";

  return <ConnectedEmailAuth siteOrigin={signupReady ? getOptionalSiteOrigin() : null}
    signupReady={signupReady}
    initialMode={initialMode}
    introCompleted={introCompleted}
    recoveryReady={passwordRecoveryPreviewReady()} returnTo={returnTo} />;
}
