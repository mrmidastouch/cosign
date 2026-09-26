export type CircleInvitationTargetStatus =
  | "none" | "loading" | "available" | "unavailable" | "unknown";

export function circleInvitationTargetStatus(input: {
  invitationId: string | null | undefined;
  communityReady: boolean;
  circlesReady: boolean;
  loadState: "loading" | "ready" | "error";
  invitationIds?: readonly string[];
}): CircleInvitationTargetStatus {
  if (!input.invitationId) return "none";
  if (!input.communityReady || !input.circlesReady) return "unavailable";
  if (input.loadState === "loading") return "loading";
  if (input.loadState === "error") return "unknown";
  return input.invitationIds?.some((id) =>
    id.toLowerCase() === input.invitationId?.toLowerCase())
    ? "available" : "unavailable";
}
