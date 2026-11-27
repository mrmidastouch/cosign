export type CreatorProgressionSnapshot = {
  credits_balance: number;
  rank_configured: boolean;
  current_rank_key: string | null;
  current_rank_name: string | null;
  current_rank_credits: number | null;
  next_rank_key: string | null;
  next_rank_name: string | null;
  next_rank_credits: number | null;
  credits_to_next_rank: number | null;
  milestones_completed: number;
  milestones_total: number;
  private_campaign_access: boolean;
};

type ProgressionRpcClient = {
  rpc: (name: "get_my_creator_progression") => PromiseLike<{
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

function nullableCount(value: unknown): number | null | undefined {
  return value === null ? null : count(value) ?? undefined;
}

function nullableText(value: unknown): string | null | undefined {
  return value === null ? null
    : typeof value === "string" && value.length > 0 ? value : undefined;
}

export function parseCreatorProgression(value: unknown): CreatorProgressionSnapshot | null {
  if (!Array.isArray(value) || value.length !== 1) return null;
  const row = object(value[0]);
  if (!row) return null;

  const creditsBalance = count(row.credits_balance);
  const milestonesCompleted = count(row.milestones_completed);
  const milestonesTotal = count(row.milestones_total);
  const nullableFields = [
    row.current_rank_key, row.current_rank_name, row.current_rank_credits,
    row.next_rank_key, row.next_rank_name, row.next_rank_credits,
    row.credits_to_next_rank,
  ];
  const currentRankKey = nullableText(nullableFields[0]);
  const currentRankName = nullableText(nullableFields[1]);
  const currentRankCredits = nullableCount(nullableFields[2]);
  const nextRankKey = nullableText(nullableFields[3]);
  const nextRankName = nullableText(nullableFields[4]);
  const nextRankCredits = nullableCount(nullableFields[5]);
  const creditsToNextRank = nullableCount(nullableFields[6]);
  const currentRankEmpty = currentRankKey === null && currentRankName === null
    && currentRankCredits === null;
  const currentRankComplete = currentRankKey !== null && currentRankName !== null
    && currentRankCredits !== null;
  const nextRankEmpty = nextRankKey === null && nextRankName === null
    && nextRankCredits === null;
  const nextRankComplete = nextRankKey !== null && nextRankName !== null
    && nextRankCredits !== null;

  if (creditsBalance === null || milestonesCompleted === null
      || milestonesTotal === null || typeof row.rank_configured !== "boolean"
      || typeof row.private_campaign_access !== "boolean"
      || currentRankKey === undefined || currentRankName === undefined
      || currentRankCredits === undefined || nextRankKey === undefined
      || nextRankName === undefined || nextRankCredits === undefined
      || creditsToNextRank === undefined
      || milestonesCompleted > milestonesTotal
      || (!currentRankEmpty && !currentRankComplete)
      || (!nextRankEmpty && !nextRankComplete)
      || (!row.rank_configured && (milestonesTotal !== 0 || milestonesCompleted !== 0
        || !currentRankEmpty || !nextRankEmpty || creditsToNextRank !== null
        || row.private_campaign_access))
      || (row.rank_configured && ((currentRankEmpty && nextRankEmpty)
        || (milestonesTotal === 0 && (currentRankCredits !== 0 || !nextRankEmpty))))
      || (row.private_campaign_access && currentRankEmpty)
      || (currentRankCredits !== null && currentRankCredits > creditsBalance)
      || (nextRankCredits !== null && nextRankCredits <= creditsBalance)
      || (nextRankCredits === null && creditsToNextRank !== null)
      || (nextRankCredits !== null
        && creditsToNextRank !== nextRankCredits - creditsBalance)
      || (currentRankCredits !== null && nextRankCredits !== null
        && nextRankCredits <= currentRankCredits)) {
    return null;
  }

  return {
    credits_balance: creditsBalance,
    rank_configured: row.rank_configured,
    current_rank_key: currentRankKey,
    current_rank_name: currentRankName,
    current_rank_credits: currentRankCredits,
    next_rank_key: nextRankKey,
    next_rank_name: nextRankName,
    next_rank_credits: nextRankCredits,
    credits_to_next_rank: creditsToNextRank,
    milestones_completed: milestonesCompleted,
    milestones_total: milestonesTotal,
    private_campaign_access: row.private_campaign_access,
  };
}

export async function loadMyCreatorProgression(client: unknown): Promise<CreatorProgressionSnapshot | null> {
  try {
    const rpcClient = client as ProgressionRpcClient;
    const { data, error } = await rpcClient.rpc("get_my_creator_progression");
    if (error) return null;
    return parseCreatorProgression(data);
  } catch {
    return null;
  }
}
