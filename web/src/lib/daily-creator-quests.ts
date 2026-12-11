import { withBoardReadTimeout } from "./creator-board-read-timeout.ts";

export type DailyCreatorQuest = {
  task_key: string; title: string; category: "recurring" | "side";
  target: number; progress: number; reward_credits: number; completed: boolean;
};
export type DailyCreatorQuests = {local_date: string; time_zone: string; ends_at: string; quests: DailyCreatorQuest[]};
/** A transient server refresh must not erase a mounted owner's verified day. */
export function reconcileDailyQuestSnapshot(
  previous: DailyCreatorQuests | null, incoming: DailyCreatorQuests | null,
  failed: boolean, sameOwner: boolean, enabled: boolean,
): DailyCreatorQuests | null {
  if (!enabled || !sameOwner) return incoming;
  if (failed) return previous;
  // A server-rendered refresh can finish after the mounted client has already
  // loaded the next day. Keep the newer frozen day, but honor an explicit
  // unavailable response so disabled or unverifiable rewards disappear.
  if (previous && incoming && Date.parse(incoming.ends_at) < Date.parse(previous.ends_at)) return previous;
  return incoming;
}
function record(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === "object" && !Array.isArray(value) ? value as Record<string, unknown> : null;
}
function positiveInteger(value: unknown, max: number): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 1 && value <= max;
}
// An unavailable or unverified configuration falls back to verified tasks.
export function parseDailyCreatorQuests(value: unknown): DailyCreatorQuests | null {
  const data = record(value);
  if (!data || data.state !== "ready" || data.awards_enabled !== true
    || typeof data.local_date !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(data.local_date)
    || typeof data.time_zone !== "string" || data.time_zone.length < 1 || data.time_zone.length > 80
    || typeof data.ends_at !== "string" || !Number.isFinite(Date.parse(data.ends_at))
    || !Array.isArray(data.quests) || data.quests.length < 3 || data.quests.length > 4) return null;
  const quests: DailyCreatorQuest[] = [];
  for (const item of data.quests) {
    const row = record(item);
    if (!row || typeof row.task_key !== "string" || !/^[a-z][a-z0-9_]{0,79}$/.test(row.task_key)
      || typeof row.title !== "string" || row.title.trim() !== row.title || row.title.length < 1 || row.title.length > 100
      || (row.category !== "recurring" && row.category !== "side") || !positiveInteger(row.target, 10)
      || !positiveInteger(row.reward_credits, 1000) || typeof row.progress !== "number" || !Number.isSafeInteger(row.progress)
      || row.progress < 0 || row.progress > row.target || row.verification_available !== true
      || typeof row.completed !== "boolean" || (row.completed && row.progress !== row.target)) return null;
    quests.push({task_key: row.task_key, title: row.title, category: row.category, target: row.target,
      progress: row.progress, reward_credits: row.reward_credits, completed: row.completed});
  }
  if (new Set(quests.map((row) => row.task_key)).size !== quests.length || quests.filter((row) => row.category === "side").length !== 1) return null;
  return {local_date: data.local_date, time_zone: data.time_zone, ends_at: data.ends_at, quests};
}
export type DailyQuestsRpcClient = {
  rpc: (name: "get_my_daily_quest_snapshot") => PromiseLike<{ data: unknown; error: unknown }>;
};

export async function loadMyDailyCreatorQuests(client: DailyQuestsRpcClient): Promise<DailyCreatorQuests | null> {
  const result = await refreshMyDailyCreatorQuests(client);
  return result.kind === "ready" ? result.quests : null;
}

// A failed read keeps a mounted snapshot; an explicit unavailable response
// removes it so disabled or unverifiable rewards are never shown as active.
export async function refreshMyDailyCreatorQuests(client: DailyQuestsRpcClient, timeoutMs = 15000): Promise<
  {kind: "ready"; quests: DailyCreatorQuests} | {kind: "unavailable"} | {kind: "failed"}
> {
  try {
    const {data, error} = await withBoardReadTimeout(Promise.resolve(client.rpc("get_my_daily_quest_snapshot")), timeoutMs);
    if (error) return {kind: "failed"};
    const quests = parseDailyCreatorQuests(data);
    return quests ? {kind: "ready", quests} : {kind: "unavailable"};
  } catch { return {kind: "failed"}; }
}
