import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { DealCompletionDisputesQueue } from "@/components/staff/deal-completion-disputes-queue";
import { StaffProtectedPage } from "@/components/staff/staff-protected-page";
import { dealCompletionDisputesPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { listStaffDisputes } from "@/lib/supabase/deal-completion-disputes";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Completion disputes · Cosign",
  robots: { index: false, follow: false },
};

export default async function StaffDealDisputesPage() {
  if (!dealCompletionDisputesPreviewReady()
      || process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true") notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();
  let initial;
  try {
    initial = await listStaffDisputes(client, "all");
  } catch {
    notFound();
  }
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  return <StaffProtectedPage client={client} userId={data.user.id} appearance={appearance}>
    {session => <DealCompletionDisputesQueue initial={initial} session={session} appearance={appearance}/>}
  </StaffProtectedPage>;
}
