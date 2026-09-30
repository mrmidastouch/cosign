import type { CreatorSocialConnection, SocialPlatform } from "./supabase/applications";
import type { PublicCampaignDetail } from "./supabase/public-campaign-detail";

export type AccountEligibility = {
  accounts: CreatorSocialConnection[];
  accountRequired: boolean;
  ruleAvailable: boolean;
  requiredTwoAccountPlatforms: SocialPlatform[];
};

export function exceedsApplicationPlatformLimit(
  selectedIds: string[],
  accounts: CreatorSocialConnection[],
  requiredTwoAccountPlatforms: SocialPlatform[] = [],
): boolean {
  const counts = new Map<SocialPlatform, number>();
  const accountsById = new Map(accounts.map((account) => [account.id, account]));
  for (const id of selectedIds) {
    const platform = accountsById.get(id)?.platform;
    if (platform) counts.set(platform, (counts.get(platform) ?? 0) + 1);
  }
  return [...counts].some(([platform, count]) =>
    count > (requiredTwoAccountPlatforms.includes(platform) ? 2 : 1));
}

export function hasDuplicateApplicationPlatforms(
  selectedIds: string[],
  accounts: CreatorSocialConnection[],
  requiredTwoAccountPlatforms: SocialPlatform[] = [],
): boolean {
  return exceedsApplicationPlatformLimit(selectedIds, accounts, requiredTwoAccountPlatforms);
}

export function wouldDuplicateApplicationPlatform(
  selectedIds: string[],
  candidateId: string,
  accounts: CreatorSocialConnection[],
  requiredTwoAccountPlatforms: SocialPlatform[] = [],
): boolean {
  const candidate = accounts.find((account) => account.id === candidateId);
  if (!candidate) return false;
  const alreadySelected = selectedIds.filter((id) => id !== candidateId
    && accounts.find((account) => account.id === id)?.platform === candidate.platform).length;
  return alreadySelected >= (requiredTwoAccountPlatforms.includes(candidate.platform) ? 2 : 1);
}

export function missingRequiredAccountPairs(
  selectedIds: string[],
  accounts: CreatorSocialConnection[],
  requiredTwoAccountPlatforms: SocialPlatform[],
): SocialPlatform[] {
  return requiredTwoAccountPlatforms.filter((platform) =>
    selectedIds.filter((id) => accounts.find((account) => account.id === id)?.platform === platform).length !== 2);
}

export function eligibleApplicationAccounts(
  detail: Pick<PublicCampaignDetail, "campaign_type" | "ugc" | "required_two_account_platforms">,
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
        return { accounts: [], accountRequired: true, ruleAvailable: false,
          requiredTwoAccountPlatforms: detail.required_two_account_platforms ?? [] };
      }
      allowed = [required as SocialPlatform];
    }
  }
  const requiredTwoAccountPlatforms = detail.required_two_account_platforms ?? [];
  return {
    accounts: connections.filter((connection) => connection.ownership_verified_at !== null
      && ["connected", "sync_pending", "healthy"].includes(connection.state)
      && (allowed === null || allowed.includes(connection.platform))),
    accountRequired: allowed !== null || requiredTwoAccountPlatforms.length > 0,
    ruleAvailable: true,
    requiredTwoAccountPlatforms,
  };
}
