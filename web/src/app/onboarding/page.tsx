import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { ConnectedOnboardingStart } from "@/components/onboarding/onboarding-start";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import {
  brandDeskPreviewReady, creatorDeskPreviewReady,
  emailAuthPreviewReady, onboardingPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { SignOutControl } from "@/components/auth/sign-out-control";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

// This prelaunch route stays closed until Auth callbacks and later onboarding
// steps can be exercised with real accounts. It is never linked publicly.
export default async function OnboardingPage() {
  if (!onboardingPreviewReady()) notFound();

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");

  return <>
    <SignOutControl destination={emailAuthPreviewReady() ? "/auth" : "/"} />
    <ConnectedOnboardingStart deskReady={{
      creator: creatorDeskPreviewReady(),
      brand: brandDeskPreviewReady(),
    }} />
  </>;
}
