/**
 * The signed-out product tour is a development/review surface, not a beta
 * entry path. Keep it off unless the current environment opts in explicitly.
 */
export function accountlessDemoPreviewReady(): boolean {
  // Beta and production must require a real account. Keep the signed-out tour
  // available only to local development and explicitly configured review builds.
  if (process.env.NODE_ENV === "production"
      || process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV === "production") return false;
  return process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW === "true";
}
