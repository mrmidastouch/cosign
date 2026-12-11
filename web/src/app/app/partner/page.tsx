import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { PartnerWorkspace } from "@/components/partner/partner-workspace";
import { partnerWorkspaceReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { hasCurrentPartnerAccount } from "@/lib/supabase/partner-workspace";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { getRequestAuthResponse } from "@/lib/supabase/request-scope";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { title: "Partner workspace · Cosign", robots: { index: false, follow: false } };

export default async function PartnerPage() {
  if (!partnerWorkspaceReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await getRequestAuthResponse(client);
  if (error || !data.user) return redirectToSignIn();
  if (!await hasCurrentPartnerAccount(client).catch(() => false)) notFound();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  return <PartnerWorkspace key={data.user.id} ownerId={data.user.id} appearance={appearance}/>;
}
