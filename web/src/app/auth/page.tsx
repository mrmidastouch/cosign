import type { Metadata } from "next";
import { cookies } from "next/headers";
import { notFound, redirect } from "next/navigation";
import { ConnectedEmailAuth } from "@/components/auth/email-auth-screen";
import { ONBOARDING_INTRO_COOKIE_NAME } from "@/lib/onboarding-intro";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import {
  emailAuthPreviewReady, passwordRecoveryPreviewReady, supportTicketsPreviewReady,
} from "@/lib/onboarding-preview-gate";
import { getSiteOrigin } from "@/lib/site-origin";
import { resolveEmailAuthReturnTo } from "@/lib/supabase/email-auth";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

type PageProps = { searchParams: Promise<{ next?: string }> };

export default async function EmailAuthPage({ searchParams }: PageProps) {
  if (!emailAuthPreviewReady()) notFound();
  const query = await searchParams;
  const requestedReturnTo = resolveEmailAuthReturnTo(query.next);
  const returnTo = requestedReturnTo !== "/onboarding" && !supportTicketsPreviewReady()
    ? "/onboarding" : requestedReturnTo;

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (!error && data.user) redirect(returnTo);
  const introCompleted = (await cookies()).get(ONBOARDING_INTRO_COOKIE_NAME)?.value === "1";

  return <ConnectedEmailAuth siteOrigin={getSiteOrigin()}
    introCompleted={introCompleted}
    recoveryReady={passwordRecoveryPreviewReady()} returnTo={returnTo} />;
}
