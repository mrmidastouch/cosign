import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { NewPasswordScreen } from "@/components/auth/new-password-screen";
import { passwordRecoveryReady } from "@/lib/onboarding-preview-gate";
import { loadAppearance } from "@/lib/supabase/appearance";
import { passwordRecoveryFailurePath, resolvePasswordRecoveryReturnTo } from "@/lib/supabase/email-auth-routing.mjs";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function NewPasswordPage({ searchParams }: {
  searchParams: Promise<{ next?: string | string[] }>;
}) {
  if (!passwordRecoveryReady()) notFound();
  const { next } = await searchParams;
  const returnTo = resolvePasswordRecoveryReturnTo(next);
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error) redirect(passwordRecoveryFailurePath("password_recovery_session_unavailable", returnTo));
  if (!data.user) redirect(passwordRecoveryFailurePath("password_recovery_link_failed", returnTo));
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  return <NewPasswordScreen appearance={appearance} expectedUserId={data.user.id} returnTo={returnTo} />;
}
