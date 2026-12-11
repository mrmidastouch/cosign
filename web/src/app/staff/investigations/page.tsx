import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { StaffProtectedPage } from "@/components/staff/staff-protected-page";
import { StaffCampaignDealInvestigation } from "@/components/staff/staff-campaign-deal-investigation";
import { loadAppearance } from "@/lib/supabase/appearance";
import { loadAccountSignupIdentities } from "@/lib/supabase/onboarding";
import {
  getStaffCampaignDealInvestigation,
  StaffCampaignDealInvestigationError,
} from "@/lib/supabase/staff-campaign-deal-investigation";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { redirectToSignIn } from "@/lib/supabase/redirect-to-sign-in";

export const dynamic = "force-dynamic";
export const metadata: Metadata = {
  title: "Campaign and deal investigation · Staff · Cosign",
  robots: { index: false, follow: false },
};

type SearchValue = string | string[] | undefined;
function oneValue(value: SearchValue): string | null | false {
  if (value === undefined) return null;
  return typeof value === "string" ? value : false;
}

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export default async function StaffCampaignDealInvestigationPage({ searchParams }: {
  searchParams: Promise<{ type?: SearchValue; id?: SearchValue }>;
}) {
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH !== "true"
      || process.env.COSIGN_ENABLE_STAFF_CAMPAIGN_DEAL_INVESTIGATION !== "true") notFound();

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
  const rawType = oneValue(params.type);
  const rawId = oneValue(params.id);
  const entityType = rawType === "deal" ? "deal" : "campaign";
  const entityId = rawId === null || rawId === false ? "" : rawId.trim();
  const appearance = await loadAppearance(client).catch(() => null) ?? "system";
  if (rawType === null && rawId === null) {
    return <StaffCampaignDealInvestigation appearance={appearance} entityType="campaign"
      entityId="" result={null} state="empty-query"/>;
  }
  if ((rawType !== "campaign" && rawType !== "deal") || rawId === null || rawId === false
      || !uuid.test(entityId)) {
    return <StaffCampaignDealInvestigation appearance={appearance} entityType={entityType}
      entityId={entityId} result={null} state="invalid"/>;
  }

  try {
    const result = await getStaffCampaignDealInvestigation(client, { entityType: rawType, entityId });
    return <StaffProtectedPage client={client} userId={data.user.id} appearance={appearance}>
      {() => <StaffCampaignDealInvestigation appearance={appearance} entityType={rawType}
        entityId={entityId} result={result} state="ready"/>}
    </StaffProtectedPage>;
  } catch (cause) {
    if (cause instanceof StaffCampaignDealInvestigationError
        && (cause.operation === "denied" || cause.operation === "invalid")) notFound();
    return <StaffCampaignDealInvestigation appearance={appearance} entityType={entityType}
      entityId={entityId} result={null} state="unavailable"/>;
  }
}
