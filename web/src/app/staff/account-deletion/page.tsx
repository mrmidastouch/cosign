import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { AccountDeletionReviewQueue } from "@/components/staff/account-deletion-review-queue";
import {
  AccountDeletionReviewError,
  listAccountDeletionReviewQueue,
  type AccountDeletionReviewPage,
} from "@/lib/supabase/account-deletion-review";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Account deletion requests · Staff · Cosign",
  robots: { index: false, follow: false },
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export default async function AccountDeletionReviewPage({ searchParams }: {
  searchParams: Promise<{ before_at?: string | string[]; before_id?: string | string[] }>;
}) {
  if (process.env.COSIGN_ENABLE_ACCOUNT_DELETION_REVIEW_QUEUE !== "true") notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();

  try {
    const identity = await loadAccountSignupIdentities(client);
    if (identity.role !== "staff") notFound();
  } catch {
    notFound();
  }

  const params = await searchParams;
  const beforeAt = typeof params.before_at === "string" ? params.before_at : null;
  const beforeID = typeof params.before_id === "string" ? params.before_id : null;
  const cursorValid = (beforeAt === null && beforeID === null)
    || (beforeAt !== null && beforeID !== null && uuid.test(beforeID)
      && Number.isFinite(Date.parse(beforeAt)));
  if (!cursorValid) notFound();

  let page: AccountDeletionReviewPage;
  try {
    page = await listAccountDeletionReviewQueue(client,
      beforeAt && beforeID ? { confirmed_at: beforeAt, request_id: beforeID } : null);
  } catch (cause) {
    // Capability is checked in the audited MFA-gated database RPC. Missing
    // capability and an expired MFA session must not reveal queue metadata.
    if (cause instanceof AccountDeletionReviewError && cause.operation === "denied") notFound();
    const appearance = await loadAppearance(client).catch(() => null) ?? "system";
    return <AccountDeletionReviewQueue key={data.user.id} userId={data.user.id} page={null} appearance={appearance}/>;
  }

  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  return <AccountDeletionReviewQueue key={data.user.id} userId={data.user.id} page={page} appearance={appearance}/>;
}
