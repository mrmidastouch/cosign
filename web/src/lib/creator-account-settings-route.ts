import type { CreatorOnboardingResume } from "./supabase/onboarding-resume";

export type CreatorAccountSettingsEntry<T> =
  | { kind: "ready"; profileId: string; accounts: T }
  | { kind: "not_ready" }
  | { kind: "retry" };

export async function resolveCreatorAccountSettingsEntry<T>(
  loadResume: () => Promise<CreatorOnboardingResume>,
  loadAccounts: (profileId: string) => Promise<T>,
): Promise<CreatorAccountSettingsEntry<T>> {
  try {
    const resume = await loadResume();
    if (resume.kind !== "creator_ready") return { kind: "not_ready" };
    const accounts = await loadAccounts(resume.profileId);
    return { kind: "ready", profileId: resume.profileId, accounts };
  } catch {
    return { kind: "retry" };
  }
}
