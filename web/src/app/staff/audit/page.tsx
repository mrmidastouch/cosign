import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { StaffAuditTrail } from "@/components/staff/staff-audit-trail";
import { StaffSessionBoundary } from "@/components/staff/staff-session-boundary";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import {
  canReadStaffAuditEvents, listStaffAuditEvents, type StaffAuditPage,
  StaffAuditTrailError,
} from "@/lib/supabase/staff-audit-trail";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";
import { readStaffSession } from "@/lib/supabase/staff-session";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Audit trail · Staff · Cosign",
  robots: { index: false, follow: false },
};

type SearchValue = string | string[] | undefined;
function oneValue(value: SearchValue): string | null | false {
  if (value === undefined) return null;
  return typeof value === "string" ? value : false;
}

export default async function StaffAuditTrailPage({ searchParams }: {
  searchParams: Promise<{
    action?: SearchValue;
    subject_type?: SearchValue;
    before_id?: SearchValue;
  }>;
}) {
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true"
      || process.env.COSIGN_ENABLE_STAFF_AUDIT_TRAIL !== "true") notFound();

  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) return redirectToSignIn();

  try {
    const identity = await loadAccountSignupIdentities(client);
    if (identity.role !== "staff") notFound();
  } catch {
    notFound();
  }
  const session = await readStaffSession(client).catch(() => null);
  if (!session || session.userId !== data.user.id) notFound();

  const query = await searchParams;
  const actionValue = oneValue(query.action);
  const subjectTypeValue = oneValue(query.subject_type);
  const action = actionValue === "" ? null : actionValue;
  const subjectType = subjectTypeValue === "" ? null : subjectTypeValue;
  const beforeId = oneValue(query.before_id);
  const filtersValid = action !== false && subjectType !== false && beforeId !== false
    && (action === null || /^[a-z0-9_:-]{1,80}$/.test(action))
    && (subjectType === null || /^[a-z0-9_:-]{1,80}$/.test(subjectType))
    && (beforeId === null || (/^[1-9][0-9]{0,18}$/.test(beforeId)
      && BigInt(beforeId) <= BigInt("9223372036854775807")));
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";

  const actionFilter = typeof action === "string" ? action : null;
  const subjectFilter = typeof subjectType === "string" ? subjectType : null;
  const cursor = typeof beforeId === "string" ? beforeId : null;
  let auditAccess: boolean | null = null;
  let page: StaffAuditPage | null = null;
  let state: "ready" | "invalid" | "unavailable";
  try {
    auditAccess = await canReadStaffAuditEvents(client);
    if (auditAccess === false || (auditAccess === null && !filtersValid)) {
      throw new StaffAuditTrailError("denied");
    }
    if (filtersValid) {
      page = await listStaffAuditEvents(client, {
        beforeId: cursor,
        action: actionFilter,
        subjectType: subjectFilter,
      });
    }
    state = filtersValid ? "ready" : "invalid";
  } catch (cause) {
    if (cause instanceof StaffAuditTrailError
        && (cause.operation === "denied" || cause.operation === "invalid")) notFound();
    state = "unavailable";
  }
  return <StaffSessionBoundary key={session.sessionId} session={session} appearance={appearance}
    checkAuditAccess={auditAccess === true}>
    <StaffAuditTrail appearance={appearance} events={page?.events ?? null}
      filters={{ action: actionFilter ?? "", subjectType: subjectFilter ?? "" }}
      nextBeforeId={page?.nextBeforeId ?? null} hasMore={page?.hasMore ?? false} state={state}/>
  </StaffSessionBoundary>;
}
