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

// Email signup needs a registered callback URL and confirmed mail template.
// Keep its route closed until that separate configuration has been checked.
export function emailAuthPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_EMAIL_AUTH_PREVIEW === "true" && onboardingPreviewReady();
}
