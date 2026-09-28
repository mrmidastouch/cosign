import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { StaffOperatorConsole } from "@/components/staff/staff-operator-console";
import { supportTicketsPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Staff console · Cosign",
  robots: { index: false, follow: false },
};

export default async function StaffOperatorConsolePage() {
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true") notFound();

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/auth?mode=signin&next=%2Fstaff");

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
  />;
}
