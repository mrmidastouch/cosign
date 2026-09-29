import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { ConnectedOnboardingStart } from "@/components/onboarding/onboarding-start";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import {
  brandDeskPreviewReady, creatorDeskPreviewReady,
  emailAuthPreviewReady, onboardingPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { SignOutControl } from "@/components/auth/sign-out-control";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

// This prelaunch route stays closed until Auth callbacks and later onboarding
// steps can be exercised with real accounts. It is never linked publicly.
export default async function OnboardingPage() {
  if (!onboardingPreviewReady()) notFound();

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) await redirectToSignIn();

  return <>
    <SignOutControl destination={emailAuthPreviewReady() ? "/auth?mode=signin" : "/"} />
    <ConnectedOnboardingStart deskReady={{
      creator: creatorDeskPreviewReady(),
      brand: brandDeskPreviewReady(),
    }} />
  </>;
}
