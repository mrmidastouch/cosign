import { getSupabaseConfig } from "./supabase/config";

export function onboardingPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_ONBOARDING_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}
