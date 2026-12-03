import { withBoardReadTimeout } from "./creator-board-read-timeout.ts";

/** Prefer the full status; use the legacy reader only when the status RPC is absent. */
export async function readPublicCampaignApplication<T extends { application_id: string | null }>(
  status: () => Promise<T | null>, receipt: () => Promise<string | null>, timeoutMs = 15000,
): Promise<{ status: T | null; receipt: string | null }> {
  try {
    const current = await withBoardReadTimeout(status(), timeoutMs);
    return { status: current, receipt: current?.application_id ?? null };
  } catch (error) {
    if (!error || typeof error !== "object" || !("code" in error) || error.code !== "PGRST202") throw error;
    return { status: null, receipt: await withBoardReadTimeout(receipt(), timeoutMs) };
  }
}
