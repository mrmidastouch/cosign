import type { CampaignApplicationIntake } from "./supabase/campaigns";

export function campaignIntakeLabel(
  intake: CampaignApplicationIntake,
  closesAt: string | null,
  now = new Date(),
): string {
  const deadline = closesAt ? Date.parse(closesAt) : Number.NaN;
  if (Number.isFinite(deadline) && deadline <= now.getTime()) {
    return "Applications closed";
  }
  if (intake === "open") return "Accepting applications";
  return intake === "paused" ? "Applications paused" : "Applications closed";
}

export function applicationsOpen(
  intake: CampaignApplicationIntake,
  closesAt: string | null,
  now = new Date(),
): boolean {
  if (intake !== "open") return false;
  if (!closesAt) return true;
  const deadline = Date.parse(closesAt);
  return Number.isFinite(deadline) && deadline > now.getTime();
}

export function futureApplicationDeadline(
  closesAt: string | null,
  now = new Date(),
): Date | null {
  if (!closesAt) return null;
  const deadline = new Date(closesAt);
  return Number.isFinite(deadline.getTime()) && deadline > now ? deadline : null;
}
