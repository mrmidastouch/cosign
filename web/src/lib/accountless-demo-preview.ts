/**
 * The signed-out product tour is a local QA surface, not a beta
 * entry path. Keep it off unless the current environment opts in explicitly.
 */
export function accountlessDemoPreviewReady(): boolean {
  // Beta and production builds must require a real account; local development
  // keeps the tour available for QA when its explicit flag is enabled.
  if (process.env.NODE_ENV === "production") return false;
  return process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW === "true";
}
