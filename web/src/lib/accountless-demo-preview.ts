/**
 * The signed-out product tour is a development/review surface, not a beta
 * entry path. Keep it off unless the current environment opts in explicitly.
 */
export function accountlessDemoPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW === "true";
}
