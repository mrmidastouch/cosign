const siteOrigin = "https://cosign.invalid";
const authFallbacks = new Set(["/app", "/onboarding"]);
const authenticatedPathRoots = [
  "/app",
  "/board",
  "/brand",
  "/creator",
  "/deals",
  "/notifications",
  "/onboarding",
  "/settings",
  "/staff",
];
const redirectQueryNames = new Set([
  "callback", "callback_url", "callback_uri", "callbackurl", "continue", "continue_url",
  "destination", "destination_url", "next", "redirect", "redirect_to", "redirect_url",
  "redirect_uri", "redirectto", "redirecturl", "redirecturi", "return", "return_to",
  "return_url", "returnto", "target", "target_url", "to", "url",
]);

export function isAuthenticatedReturnPath(pathname) {
  return typeof pathname === "string" && authenticatedPathRoots.some((root) =>
    pathname === root || pathname.startsWith(`${root}/`),
  );
}

export function resolveEmailAuthReturnTo(value, fallback = "/onboarding") {
  const safeFallback = authFallbacks.has(fallback) ? fallback : "/onboarding";
  if (typeof value !== "string" || !value.startsWith("/") || value.startsWith("//")
      || value.includes("\\") || /[\u0000-\u001f\u007f]/.test(value)) {
    return safeFallback;
  }

  let target;
  try {
    target = new URL(value, siteOrigin);
  } catch {
    return safeFallback;
  }
  if (target.origin !== siteOrigin || target.hash) return safeFallback;

  if (target.pathname === "/onboarding" && !target.search) return "/onboarding";
  if (!isAuthenticatedReturnPath(target.pathname)) return safeFallback;
  for (const name of target.searchParams.keys()) {
    if (redirectQueryNames.has(name.toLowerCase())) return safeFallback;
  }
  return `${target.pathname}${target.search}`;
}

export function emailAuthSignInHref(returnTo, fallback = "/app") {
  const next = resolveEmailAuthReturnTo(returnTo, fallback);
  const query = new URLSearchParams({ mode: "signin", next });
  return `/auth?${query.toString()}`;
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
