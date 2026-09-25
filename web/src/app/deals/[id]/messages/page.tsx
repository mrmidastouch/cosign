import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { DealConversation } from "@/components/deals/deal-conversation";
import { dealChatPreviewReady } from "@/lib/onboarding-preview-gate";
import { loadCreatorOnboardingResume } from "@/lib/supabase/onboarding-resume";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { validDealId } from "@/lib/supabase/deal-messages";

export const dynamic = "force-dynamic";
export const metadata: Metadata = { robots: { index: false, follow: false } };

export default async function DealMessagesPage({
  params,
}: { params: Promise<{ id: string }> }) {
  if (!dealChatPreviewReady()) notFound();
  const { id } = await params;
  if (!validDealId(id)) notFound();
  const client = await createServerSupabaseClient();
  const { data, error } = await client.auth.getUser();
  if (error || !data.user) redirect("/");
  const resume = await loadCreatorOnboardingResume(client);
  if (resume.kind !== "creator_ready") notFound();
  return <DealConversation dealId={id.toLowerCase()} userId={data.user.id} />;
}
