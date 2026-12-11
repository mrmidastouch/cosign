"use client";

import { CampaignBriefError } from "@/components/campaigns/campaign-brief-error";

export default function BoardCampaignError({ reset }: { error: Error & { digest?: string }; reset: () => void }) {
  return <CampaignBriefError reset={reset} directoryHref="/board" />;
}
