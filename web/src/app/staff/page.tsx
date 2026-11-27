import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { StaffOperatorConsole } from "@/components/staff/staff-operator-console";
import { dealCompletionDisputesPreviewReady, partnerWorkspaceReady, supportTicketsPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Staff console · Cosign",
  robots: { index: false, follow: false },
};

export default async function StaffOperatorConsolePage() {
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true") notFound();

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) await redirectToSignIn();

  let identities: Awaited<ReturnType<typeof loadAccountSignupIdentities>>;
  try {
    identities = await loadAccountSignupIdentities(client);
  } catch {
    notFound();
  }
  if (identities.role !== "staff") notFound();

  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  return <StaffOperatorConsole
    appearance={appearance}
    supportQueueEnabled={supportTicketsPreviewReady()}
    disputesEnabled={dealCompletionDisputesPreviewReady()}
    accountDeletionReviewQueueEnabled={
      process.env.COSIGN_ENABLE_ACCOUNT_DELETION_REVIEW_QUEUE === "true"
    }
    auditTrailEnabled={process.env.COSIGN_ENABLE_STAFF_AUDIT_TRAIL === "true"}
    staffAccessManagementEnabled={process.env.COSIGN_ENABLE_STAFF_ACCESS_MANAGEMENT === "true"}
    partnerAccessEnabled={partnerWorkspaceReady()}
    accountLookupEnabled={process.env.COSIGN_ENABLE_STAFF_ACCOUNT_LOOKUP === "true"}
    campaignDealInvestigationEnabled={process.env.COSIGN_ENABLE_STAFF_CAMPAIGN_DEAL_INVESTIGATION === "true"}
    notificationDeliveryHealthEnabled={process.env.COSIGN_ENABLE_STAFF_NOTIFICATION_DELIVERY_HEALTH === "true"}
    integrationJobHealthEnabled={process.env.COSIGN_ENABLE_STAFF_INTEGRATION_JOB_HEALTH === "true"}
    referralProgramConfigurationEnabled={process.env.COSIGN_ENABLE_STAFF_REFERRAL_PROGRAM_CONFIGURATION === "true"}
  />;
}
