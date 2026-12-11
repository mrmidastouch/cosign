import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { StaffProtectedPage } from "@/components/staff/staff-protected-page";
import { StaffIntegrationJobHealth } from "@/components/staff/staff-integration-job-health";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import {
  getStaffIntegrationJobHealth,
  StaffIntegrationJobHealthError,
} from "@/lib/supabase/staff-integration-job-health";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Integration and job health · Staff · Cosign",
  robots: { index: false, follow: false },
};

export default async function StaffIntegrationJobHealthPage() {
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true"
      || process.env.COSIGN_ENABLE_STAFF_INTEGRATION_JOB_HEALTH !== "true") notFound();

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
    const health = await getStaffIntegrationJobHealth(client);
    return <StaffProtectedPage client={client} userId={data.user.id} appearance={appearance}>
      {() => <StaffIntegrationJobHealth appearance={appearance} health={health} state="ready"/>}
    </StaffProtectedPage>;
  } catch (cause) {
    if (cause instanceof StaffIntegrationJobHealthError && cause.operation === "denied") notFound();
    return <StaffIntegrationJobHealth appearance={appearance} health={null} state="unavailable"/>;
  }
}
