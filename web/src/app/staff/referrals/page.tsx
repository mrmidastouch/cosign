import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { StaffProtectedPage } from "@/components/staff/staff-protected-page";
import { StaffReferralProgramConfigurationPanel } from "@/components/staff/staff-referral-program-configuration";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import {
  getStaffReferralProgramConfiguration,
  StaffReferralProgramConfigurationError,
} from "@/lib/supabase/staff-referral-program-configuration";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Referral program settings · Staff · Cosign",
  robots: { index: false, follow: false },
};

export default async function StaffReferralProgramConfigurationPage() {
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true"
      || process.env.COSIGN_ENABLE_STAFF_REFERRAL_PROGRAM_CONFIGURATION !== "true") notFound();

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  try {
    const identity = await loadAccountSignupIdentities(client);
    if (identity.role !== "staff") notFound();
  } catch {
    notFound();
  }

  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  try {
    const configuration = await getStaffReferralProgramConfiguration(client);
    return <StaffProtectedPage client={client} userId={data.user.id} appearance={appearance}>
      {session => <StaffReferralProgramConfigurationPanel
        appearance={appearance} session={session} initialConfiguration={configuration} state="ready"/>}
    </StaffProtectedPage>;
  } catch (cause) {
    if (cause instanceof StaffReferralProgramConfigurationError && cause.operation === "denied") notFound();
    return <StaffReferralProgramConfigurationPanel
      appearance={appearance} initialConfiguration={null} state="unavailable"/>;
  }
}
