import { notFound, redirect } from "next/navigation";
import { ConnectedEmailAuth } from "@/components/auth/email-auth-screen";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { emailAuthPreviewReady, passwordRecoveryPreviewReady } from "@/lib/onboarding-preview-gate";
import { getSiteOrigin } from "@/lib/site-origin";

export const dynamic = "force-dynamic";

export default async function EmailAuthPage() {
  if (!emailAuthPreviewReady()) notFound();

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (!error && data.user) redirect("/onboarding");

  return <ConnectedEmailAuth siteOrigin={getSiteOrigin()}
    recoveryReady={passwordRecoveryPreviewReady()} />;
}
