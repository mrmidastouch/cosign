import { withBoardReadTimeout } from "./creator-board-read-timeout.ts";

/** Prefer the full status; only use the legacy receipt reader when that read fails promptly. */
export async function readPublicCampaignApplication<T extends { application_id: string | null }>(
  status: () => Promise<T | null>, receipt: () => Promise<string | null>, timeoutMs = 15000,
): Promise<{ status: T | null; receipt: string | null }> {
  try {
    const current = await withBoardReadTimeout(status(), timeoutMs);
    return { status: current, receipt: current?.application_id ?? null };
  } catch (error) {
    if (error instanceof Error && error.message === "board_read_timeout") throw error;
    return { status: null, receipt: await withBoardReadTimeout(receipt(), timeoutMs) };
  }
}
