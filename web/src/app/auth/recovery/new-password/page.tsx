import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { NewPasswordScreen } from "@/components/auth/new-password-screen";
import { passwordRecoveryPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function NewPasswordPage() {
  if (!passwordRecoveryPreviewReady()) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/auth?mode=signin");
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  return <NewPasswordScreen appearance={appearance} />;
}
