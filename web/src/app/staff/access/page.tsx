import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { StaffProtectedPage } from "@/components/staff/staff-protected-page";
import { StaffAccessManagement } from "@/components/staff/staff-access-management";
import { StaffAccessManagementError, listStaffAccess } from "@/lib/supabase/staff-access-management";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Staff access · Cosign",
  robots: { index: false, follow: false },
};

export default async function StaffAccessManagementPage() {
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true"
      || process.env.COSIGN_ENABLE_STAFF_ACCESS_MANAGEMENT !== "true") notFound();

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
    const members = await listStaffAccess(client);
    return <StaffProtectedPage client={client} userId={data.user.id} appearance={appearance}>
      {session => <StaffAccessManagement appearance={appearance} session={session}
        initialMembers={members} initialState="ready"/>}
    </StaffProtectedPage>;
  } catch (cause) {
    const state = cause instanceof StaffAccessManagementError && cause.operation === "denied"
      ? "denied" : "unavailable";
    return <StaffAccessManagement appearance={appearance} session={null}
      initialMembers={[]} initialState={state}/>;
  }
}
