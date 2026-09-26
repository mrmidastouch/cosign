const emailAuthDestinations = new Set([
  "/app",
  "/app/support",
  "/app/support?mode=bug",
]);

export function resolveEmailAuthReturnTo(value, fallback = "/onboarding") {
  return value && emailAuthDestinations.has(value) ? value : fallback;
}
