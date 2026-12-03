import { withBoardReadTimeout } from "./creator-board-read-timeout.ts";

export type CreatorQuest = {
  task_key: string;
  title: string;
  description: string;
  completed_count: number;
  reward_credits: number;
  repeatable: boolean;
};

type CreatorQuestsRpcClient = {
  rpc: (name: "get_my_creator_quests") => PromiseLike<{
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

function parseQuest(value: unknown): CreatorQuest | null {
  const row = object(value);
  if (!row) return null;

  const completedCount = count(row.completed_count);
  const rewardCredits = count(row.reward_credits);
  if (typeof row.task_key !== "string" || !/^[a-z][a-z0-9_]{0,79}$/.test(row.task_key)
      || typeof row.title !== "string" || row.title.trim() !== row.title
      || row.title.length < 1 || row.title.length > 120
      || typeof row.description !== "string" || row.description.trim() !== row.description
      || row.description.length < 1 || row.description.length > 500
      || completedCount === null || rewardCredits === null
      || typeof row.repeatable !== "boolean") return null;

  return {
    task_key: row.task_key,
    title: row.title,
    description: row.description,
    completed_count: completedCount,
    reward_credits: rewardCredits,
    repeatable: row.repeatable,
  };
}

export function parseCreatorQuests(value: unknown): CreatorQuest[] | null {
  if (!Array.isArray(value) || value.length > 100) return null;
  const quests = value.map(parseQuest);
  if (quests.some((quest) => quest === null)) return null;

  const parsed = quests as CreatorQuest[];
  if (new Set(parsed.map((quest) => quest.task_key)).size !== parsed.length) return null;
  return parsed;
}

export async function loadMyCreatorQuests(client: unknown, timeoutMs = 15000): Promise<CreatorQuest[] | null> {
  try {
    const rpcClient = client as CreatorQuestsRpcClient;
    const { data, error } = await withBoardReadTimeout(Promise.resolve(rpcClient.rpc("get_my_creator_quests")), timeoutMs);
    if (error) return null;
    return parseCreatorQuests(data);
  } catch {
    return null;
  }
}
