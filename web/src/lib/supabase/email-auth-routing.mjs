const emailAuthDestinations = new Set([
  "/app",
  "/app/support",
  "/app/support?mode=bug",
]);

export function resolveEmailAuthReturnTo(value, fallback = "/onboarding") {
  return value && emailAuthDestinations.has(value) ? value : fallback;
}

export function emailAuthCallbackFailurePath(flow) {
  const recovery = flow === "recovery";
  const query = new URLSearchParams({
    mode: recovery ? "signin" : "signup",
    error: recovery ? "password_recovery_link_failed" : "email_confirmation_link_failed",
  });
  return `/auth?${query.toString()}`;
}

export function emailAuthCallbackErrorMessage(error) {
  if (error === "email_confirmation_link_failed") {
    return "We couldn’t verify this link. It may have expired or already been used. Return to sign up to request a new confirmation email.";
  }
  if (error === "password_recovery_link_failed") {
    return "We couldn’t verify this link. It may have expired or already been used. Request a new reset link to continue.";
  }
  return null;
}
