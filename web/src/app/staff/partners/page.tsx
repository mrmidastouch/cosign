import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { StaffPartnerAccess } from "@/components/partner/staff-partner-access";
import { StaffProtectedPage } from "@/components/staff/staff-protected-page";
import { partnerWorkspaceReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { checkPartnerManagementAccess, listPartnerAccounts, partnerAccessDenied } from "@/lib/supabase/partner-workspace";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "Partner access · Cosign", robots: { index: false, follow: false } };

export default async function StaffPartnerPage() {
  if (!partnerWorkspaceReady() || process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true") notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) return redirectToSignIn();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  try {
    await checkPartnerManagementAccess(client);
  } catch (cause) {
    if (partnerAccessDenied(cause)) notFound();
    return <main className="public-status">
      <h1>Partner access couldn’t load</h1>
      <Link href="/staff/partners">Try again</Link>
    </main>;
  }
  let accounts = null;
  try {
    accounts = await listPartnerAccounts(client);
  } catch (cause) {
    if (partnerAccessDenied(cause)) notFound();
  }
  return <StaffProtectedPage client={client} userId={data.user.id} appearance={appearance}>
    {session => <StaffPartnerAccess key={session.sessionId} session={session} appearance={appearance} initialAccounts={accounts}/>}
  </StaffProtectedPage>;
}
