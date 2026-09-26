export type CreatorRankMilestone = {
  rank_key: string;
  display_name: string;
  credits_required: number;
  sort_order: number;
  private_campaign_access: boolean;
  status: "current" | "earned" | "upcoming";
};

export type CreatorRankPathSnapshot = {
  credits_balance: number;
  private_campaign_access: boolean;
  rank_path: CreatorRankMilestone[];
};

type RankPathRpcClient = {
  rpc: (name: "get_my_creator_rank_path") => PromiseLike<{
    data: unknown;
    error: unknown | null;
  }>;
};

function object(value: unknown): Record<string, unknown> | null {
  return typeof value === "object" && value !== null && !Array.isArray(value)
    ? value as Record<string, unknown>
    : null;
}

function count(value: unknown): number | null {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0
    ? value
    : null;
}

function parseMilestone(value: unknown): Omit<CreatorRankMilestone, "status"> | null {
  const row = object(value);
  if (!row) return null;
  const rankKey = row.rank_key;
  const displayName = row.display_name;
  const creditsRequired = count(row.credits_required);
  const sortOrder = count(row.sort_order);
  if (typeof rankKey !== "string" || !/^[a-z][a-z0-9_]{0,39}$/.test(rankKey)
      || typeof displayName !== "string" || displayName.trim() !== displayName
      || displayName.length < 1 || displayName.length > 40
      || creditsRequired === null || sortOrder === null || sortOrder < 1
      || typeof row.private_campaign_access !== "boolean") return null;
  return {
    rank_key: rankKey,
    display_name: displayName,
    credits_required: creditsRequired,
    sort_order: sortOrder,
    private_campaign_access: row.private_campaign_access,
  };
}

export function parseCreatorRankPath(value: unknown): CreatorRankPathSnapshot | null {
  if (!Array.isArray(value) || value.length !== 1) return null;
  const row = object(value[0]);
  if (!row || !Array.isArray(row.rank_path)) return null;
  const creditsBalance = count(row.credits_balance);
  if (creditsBalance === null || typeof row.private_campaign_access !== "boolean") return null;

  const milestones = row.rank_path.map(parseMilestone);
  if (milestones.some((milestone) => milestone === null)) return null;
  const configured = milestones as Omit<CreatorRankMilestone, "status">[];
  const rankKeys = new Set<string>();
  const sortOrders = new Set<number>();
  let previousCredits = -1;
  for (const milestone of configured) {
    if (rankKeys.has(milestone.rank_key) || sortOrders.has(milestone.sort_order)
        || milestone.credits_required <= previousCredits) return null;
    rankKeys.add(milestone.rank_key);
    sortOrders.add(milestone.sort_order);
    previousCredits = milestone.credits_required;
  }

  const currentIndex = configured.reduce((current, milestone, index) =>
    milestone.credits_required <= creditsBalance ? index : current, -1);
  const currentAccess = currentIndex < 0
    ? false : configured[currentIndex].private_campaign_access;
  if (row.private_campaign_access !== currentAccess) return null;

  return {
    credits_balance: creditsBalance,
    private_campaign_access: row.private_campaign_access,
    rank_path: configured.map((milestone, index) => ({
      ...milestone,
      status: index === currentIndex ? "current"
        : index < currentIndex ? "earned" : "upcoming",
    })),
  };
}

export async function loadMyCreatorRankPath(client: unknown): Promise<CreatorRankPathSnapshot | null> {
  try {
    const rpcClient = client as RankPathRpcClient;
    const { data, error } = await rpcClient.rpc("get_my_creator_rank_path");
    if (error) return null;
    return parseCreatorRankPath(data);
  } catch {
    return null;
  }
}
