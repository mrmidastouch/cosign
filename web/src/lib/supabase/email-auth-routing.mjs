const siteOrigin = "https://cosign.invalid";
const authFallbacks = new Set(["/app", "/onboarding"]);
const onboardingRoleReturnPaths = new Set([
  "/onboarding?role=creator",
  "/onboarding?role=brand",
]);
const supportSignupReturnPaths = new Set(["/app/support", "/app/support?mode=bug"]);
const routeId = "[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}";
const workspacePattern = new RegExp(`^${routeId}$`);
const signedAgreementPattern = new RegExp(`^/agreements/${routeId}/([1-9][0-9]{0,9})$`);
const returnSections = [
  { path: new RegExp(`^/brand/campaigns/${routeId}$`), hashes: ["#deliverables"] },
  { path: new RegExp(`^/deals/${routeId}$`), hashes: [
    "#deal-agreement", "#deal-deliverables", "#deal-payment", "#deal-completion-dispute", "#deal-review",
  ] },
  { path: new RegExp(`^/brand/inbox/${routeId}$`), hashes: [
    "#deal-payment", "#deal-completion-dispute",
  ] },
];
const authenticatedPathRoots = [
  "/app",
  "/board",
  "/brand",
  "/campaigns",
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
const authCredentialQueryNames = new Set([
  "access_token", "code", "refresh_token", "sb_flow_id", "token", "token_hash",
]);

export function isAuthenticatedReturnPath(pathname) {
  return typeof pathname === "string" && (isSignedAgreementReturnPath(pathname)
    || authenticatedPathRoots.some((root) => pathname === root || pathname.startsWith(`${root}/`)));
}

function isSignedAgreementReturnPath(pathname) {
  const match = signedAgreementPattern.exec(pathname);
  return match !== null && Number(match[1]) <= 2_147_483_647;
}

function isAuthReturnSection(pathname, hash) {
  return returnSections.some(({ path, hashes }) => path.test(pathname) && hashes.includes(hash));
}

export function onboardingRoleReturnTo(role) {
  return role === "creator" || role === "brand" ? `/onboarding?role=${role}` : null;
}

export function creatorCampaignOnboardingReturnTo(campaignId, version) {
  if (typeof campaignId !== "string" || !workspacePattern.test(campaignId)
      || typeof version !== "string" || !/^[1-9]\d*$/.test(version)
      || !Number.isSafeInteger(Number(version)) || Number(version) > 2147483647) return null;
  return `/onboarding?role=creator&campaign=${campaignId.toLowerCase()}&version=${version}`;
}

export function creatorCampaignReturnTo(campaignId, version) {
  return creatorCampaignOnboardingReturnTo(campaignId, version)
    ? `/campaigns/${campaignId.toLowerCase()}?version=${version}` : null;
}

export function creatorCampaignReturnFromOnboarding(value) {
  if (typeof value !== "string" || resolveEmailAuthReturnTo(value) !== value) return null;
  const target = new URL(value, siteOrigin);
  if (target.pathname !== "/onboarding" || target.searchParams.get("role") !== "creator") return null;
  return creatorCampaignReturnTo(target.searchParams.get("campaign"), target.searchParams.get("version"));
}

export function isOnboardingRoleReturnPath(value) {
  return onboardingRoleReturnPaths.has(value);
}

export function brandWorkspaceOnboardingReturnTo(workspaceId) {
  return typeof workspaceId === "string" && workspacePattern.test(workspaceId)
    ? `/onboarding?role=brand&workspace=${workspaceId.toLowerCase()}` : null;
}

export function isSupportSignupReturnPath(value) {
  return supportSignupReturnPaths.has(value);
}

// A Brand workspace invitation token is kept in the URL fragment and browser
// session storage. Signup callbacks may carry only the validated workspace ID.
export function isBrandTeamInvitationReturnPath(value) {
  if (typeof value !== "string") return false;
  let target;
  try {
    target = new URL(value, siteOrigin);
  } catch {
    return false;
  }
  const entries = [...target.searchParams.entries()];
  return target.origin === siteOrigin && target.pathname === "/app/brand/team"
    && !target.hash && entries.length === 1 && entries[0][0] === "workspace"
    && workspacePattern.test(entries[0][1]);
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
  if (target.origin !== siteOrigin || (target.hash && !isAuthReturnSection(target.pathname, target.hash))) {
    return safeFallback;
  }

  if (target.pathname === "/onboarding") {
    if (!target.search) return "/onboarding";
    const entries = [...target.searchParams.entries()];
    if (entries.length === 3 && target.searchParams.getAll("role").length === 1
        && target.searchParams.get("role") === "creator"
        && target.searchParams.getAll("campaign").length === 1
        && target.searchParams.getAll("version").length === 1) {
      return creatorCampaignOnboardingReturnTo(target.searchParams.get("campaign"),
        target.searchParams.get("version")) ?? safeFallback;
    }
    if (entries.length === 1 && entries[0][0] === "role"
        && isOnboardingRoleReturnPath(`${target.pathname}${target.search}`)) {
      return `${target.pathname}${target.search}`;
    }
    const role = target.searchParams.get("role");
    if ((role === null || role === "brand")
        && target.searchParams.getAll("workspace").length === 1
        && entries.length <= 2 && entries.every(([key]) => key === "role" || key === "workspace")) {
      return brandWorkspaceOnboardingReturnTo(target.searchParams.get("workspace")) ?? safeFallback;
    }
    return safeFallback;
  }
  if (!isAuthenticatedReturnPath(target.pathname)) return safeFallback;
  if (isSignedAgreementReturnPath(target.pathname) && target.search) return safeFallback;
  for (const name of target.searchParams.keys()) {
    if (redirectQueryNames.has(name.toLowerCase())) return safeFallback;
  }
  return `${target.pathname}${target.search}${target.hash}`;
}

// HTTP requests omit fragments. The browser can carry a known section on the
// sign-in page after an initial redirect from a private link.
export function emailAuthReturnToWithSection(value, hash) {
  const next = resolveEmailAuthReturnTo(value);
  const target = new URL(next, siteOrigin);
  return !target.hash && isAuthReturnSection(target.pathname, hash) ? `${next}${hash}` : next;
}

export function resolveEmailSignupReturnTo(value) {
  const next = resolveEmailAuthReturnTo(value);
  const campaignOnboarding = /^\/onboarding\?role=creator&campaign=[0-9a-f-]+&version=[1-9]\d*$/.test(next);
  return isOnboardingRoleReturnPath(next) || isBrandTeamInvitationReturnPath(next)
    || isSupportSignupReturnPath(next) || campaignOnboarding ? next : "/onboarding";
}

export function emailAuthSignInHref(returnTo, fallback = "/app", forceReauthentication = false) {
  const next = resolveEmailAuthReturnTo(returnTo, fallback);
  const query = new URLSearchParams({ mode: "signin", next });
  if (forceReauthentication) query.set("reauth", "1");
  return `/auth?${query.toString()}`;
}

export function resolvePasswordRecoveryReturnTo(value) {
  const next = resolveEmailAuthReturnTo(value, "/app");
  const target = new URL(next, siteOrigin);
  for (const name of target.searchParams.keys()) {
    if (authCredentialQueryNames.has(name.toLowerCase())) return "/app";
  }
  return next;
}

export function passwordRecoveryCallbackUrl(origin, returnTo) {
  const callback = new URL("/auth/callback?flow=recovery", origin);
  const next = resolvePasswordRecoveryReturnTo(returnTo);
  if (next !== "/app") callback.searchParams.set("next", next);
  return callback.toString();
}

export function passwordRecoveryFailurePath(error, returnTo) {
  const query = new URLSearchParams({ mode: "signin", error });
  const next = resolvePasswordRecoveryReturnTo(returnTo);
  if (next !== "/app") query.set("next", next);
  return `/auth?${query.toString()}`;
}

export function emailAuthCallbackFailurePath(flow, returnTo) {
  if (flow === "recovery") return passwordRecoveryFailurePath("password_recovery_link_failed", returnTo);
  const query = new URLSearchParams({
    mode: "signup",
    error: "email_confirmation_link_failed",
  });
  const next = resolveEmailSignupReturnTo(returnTo);
  if (next !== "/onboarding") query.set("next", next);
  return `/auth?${query.toString()}`;
}

export function emailAuthCallbackErrorMessage(error) {
  if (error === "email_confirmation_link_failed") {
    return "We couldn’t verify this link. It may have expired or already been used. Return to sign up to request a new confirmation email.";
  }
  if (error === "password_recovery_link_failed") {
    return "We couldn’t verify this link. It may have expired or already been used. Request a new reset link to continue.";
  }
  if (error === "password_recovery_session_unavailable") {
    return "We couldn’t verify your reset session. Request a new reset link to continue.";
  }
  return null;
}
