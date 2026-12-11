import type { BrandWorkspaceOption } from "./supabase/onboarding-resume";
import type { BrandDraft } from "./supabase/onboarding-drafts";

export type OnboardingCheckTarget =
  | { kind: "role"; role: "creator" | "brand" }
  | { kind: "workspace"; workspaceId: string; workspaces?: BrandWorkspaceOption[] }
  | { kind: "brand_review"; draft: BrandDraft; brandName: string; workspaceId: string };

export function retryOnboardingCheck(
  target: OnboardingCheckTarget,
  chooseRole: (role: "creator" | "brand") => void,
  chooseWorkspace: (workspaceId: string, workspaces?: BrandWorkspaceOption[]) => void,
  showBrandReview: (draft: BrandDraft, brandName: string, workspaceId: string) => void,
): void {
  if (target.kind === "workspace") chooseWorkspace(target.workspaceId, target.workspaces);
  else if (target.kind === "brand_review") showBrandReview(target.draft, target.brandName, target.workspaceId);
  else chooseRole(target.role);
}

export function backFromOnboardingCheck(target: OnboardingCheckTarget):
  | { kind: "role" }
  | { kind: "choose_workspace"; workspaces: BrandWorkspaceOption[] }
  | { kind: "brand_intent"; draft: BrandDraft; brandName: string; workspaceId: string } {
  if (target.kind === "brand_review") return {
    kind: "brand_intent", draft: target.draft, brandName: target.brandName, workspaceId: target.workspaceId,
  };
  if (target.kind === "workspace" && target.workspaces) return {
    kind: "choose_workspace", workspaces: target.workspaces,
  };
  return { kind: "role" };
}
