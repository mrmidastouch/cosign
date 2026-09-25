import { notFound, redirect } from "next/navigation";
import { ConnectedOnboardingStart } from "@/components/onboarding/onboarding-start";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { onboardingPreviewReady } from "@/lib/onboarding-preview-gate";

export const dynamic = "force-dynamic";

// This prelaunch route stays closed until Auth callbacks and later onboarding
// steps can be exercised with real accounts. It is never linked publicly.
export default async function OnboardingPage() {
  if (!onboardingPreviewReady()) notFound();

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");

  return <ConnectedOnboardingStart />;
}
