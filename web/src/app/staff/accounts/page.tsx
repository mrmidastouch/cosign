import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { StaffProtectedPage } from "@/components/staff/staff-protected-page";
import { StaffAccountLookup } from "@/components/staff/staff-account-lookup";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import {
  searchStaffAccountProfiles,
  StaffAccountLookupError,
} from "@/lib/supabase/staff-account-lookup";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Account lookup · Staff · Cosign",
  robots: { index: false, follow: false },
};

type SearchValue = string | string[] | undefined;
function oneValue(value: SearchValue): string | null | false {
  if (value === undefined) return null;
  return typeof value === "string" ? value : false;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export default async function StaffAccountLookupPage({ searchParams }: {
  searchParams: Promise<{
    q?: SearchValue;
    kind?: SearchValue;
    after_name?: SearchValue;
    after_id?: SearchValue;
  }>;
}) {
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true"
      || process.env.COSIGN_ENABLE_STAFF_ACCOUNT_LOOKUP !== "true") notFound();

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
  const rawQuery = oneValue(params.q);
  const rawKind = oneValue(params.kind);
  const rawAfterName = oneValue(params.after_name);
  const rawAfterId = oneValue(params.after_id);
  const query = rawQuery === null || rawQuery === false ? "" : rawQuery.trim();
  const kind: "creator" | "brand" | null | false = rawKind === null || rawKind === "" || rawKind === "all"
    ? null
    : rawKind === "creator" || rawKind === "brand" ? rawKind : false;
  const requestKind = kind === false ? null : kind;
  const cursorValid = (rawAfterName === null && rawAfterId === null)
    || (typeof rawAfterName === "string" && rawAfterName.length >= 1
      && rawAfterName.length <= 120 && typeof rawAfterId === "string" && uuid.test(rawAfterId));
  const valid = rawQuery !== false && rawKind !== false
    && rawAfterName !== false && rawAfterId !== false
    && query.length >= 3 && query.length <= 80 && kind !== false && cursorValid;
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";

  const noQuery = query.length === 0 && rawQuery !== false && rawKind !== false
    && rawAfterName === null && rawAfterId === null && kind !== false;
  if (noQuery) return <StaffAccountLookup appearance={appearance} query="" kind={requestKind}
    profiles={[]} nextCursor={null} hasMore={false} state="empty-query"/>;
  if (!valid) return <StaffAccountLookup appearance={appearance} query={query} kind={requestKind}
    profiles={null} nextCursor={null} hasMore={false} state="invalid"/>;

  try {
    const page = await searchStaffAccountProfiles(client, {
      query,
      kind: requestKind,
      afterName: typeof rawAfterName === "string" ? rawAfterName : null,
      afterId: typeof rawAfterId === "string" ? rawAfterId : null,
    });
    return <StaffProtectedPage client={client} userId={data.user.id} appearance={appearance}>
      {() => <StaffAccountLookup appearance={appearance} query={query} kind={requestKind}
        profiles={page.profiles} nextCursor={page.nextCursor} hasMore={page.hasMore} state="ready"/>}
    </StaffProtectedPage>;
  } catch (cause) {
    if (cause instanceof StaffAccountLookupError
        && (cause.operation === "denied" || cause.operation === "invalid")) notFound();
    return <StaffAccountLookup appearance={appearance} query={query} kind={requestKind}
      profiles={null} nextCursor={null} hasMore={false} state="unavailable"/>;
  }
}
