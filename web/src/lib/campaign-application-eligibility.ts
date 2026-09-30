import type { CreatorSocialConnection, SocialPlatform } from "./supabase/applications";
import type { PublicCampaignDetail } from "./supabase/public-campaign-detail";

export type AccountEligibility = {
  accounts: CreatorSocialConnection[];
  accountRequired: boolean;
  ruleAvailable: boolean;
};

export function hasDuplicateApplicationPlatforms(
  selectedIds: string[],
  accounts: CreatorSocialConnection[],
): boolean {
  const platforms = new Set<SocialPlatform>();
  const accountsById = new Map(accounts.map((account) => [account.id, account]));
  for (const id of selectedIds) {
    const platform = accountsById.get(id)?.platform;
    if (!platform) continue;
    if (platforms.has(platform)) return true;
    platforms.add(platform);
  }
  return false;
}

export function wouldDuplicateApplicationPlatform(
  selectedIds: string[],
  candidateId: string,
  accounts: CreatorSocialConnection[],
): boolean {
  const candidate = accounts.find((account) => account.id === candidateId);
  return candidate !== undefined && selectedIds.some((id) =>
    id !== candidateId
      && accounts.find((account) => account.id === id)?.platform === candidate.platform);
}

export function eligibleApplicationAccounts(
  detail: Pick<PublicCampaignDetail, "campaign_type" | "ugc">,
  connections: CreatorSocialConnection[],
): AccountEligibility {
  let allowed: SocialPlatform[] | null = null;
  if (detail.campaign_type === "tiktok_shop") allowed = ["tiktok_shop"];
  if (detail.campaign_type === "meta_ads") allowed = ["instagram", "facebook"];
  if (detail.campaign_type === "ugc") {
    const required = detail.ugc?.required_platform?.trim().toLowerCase()
      .replace(/^tiktok shop$/, "tiktok_shop") || null;
    if (required) {
      const known: SocialPlatform[] = ["tiktok", "tiktok_shop", "instagram", "facebook", "youtube"];
      if (!known.includes(required as SocialPlatform)) {
        return { accounts: [], accountRequired: true, ruleAvailable: false };
      }
      allowed = [required as SocialPlatform];
    }
  }
  return {
    accounts: connections.filter((connection) => connection.ownership_verified_at !== null
      && ["connected", "sync_pending", "healthy"].includes(connection.state)
      && (allowed === null || allowed.includes(connection.platform))),
    accountRequired: allowed !== null,
    ruleAvailable: true,
  };
}
