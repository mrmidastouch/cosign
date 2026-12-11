import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import {
  emailAuthCallbackErrorMessage,
  emailAuthCallbackFailurePath,
  emailAuthReturnToWithSection,
  emailAuthSignInHref,
  isAuthenticatedReturnPath,
  isOnboardingRoleReturnPath,
  onboardingRoleReturnTo,
  creatorCampaignOnboardingReturnTo,
  creatorCampaignReturnTo,
  creatorCampaignReturnFromOnboarding,
  passwordRecoveryCallbackUrl,
  passwordRecoveryFailurePath,
  resolveEmailAuthReturnTo,
  resolveEmailSignupReturnTo,
  resolvePasswordRecoveryReturnTo,
} from "../src/lib/supabase/email-auth-routing.mjs";

const source = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("Creator signup carries only an exact public campaign and version through onboarding", () => {
  const id = "eaac67ae-315f-4794-8272-09cc29e4de7c";
  const next = `/onboarding?role=creator&campaign=${id}&version=12`;
  assert.equal(creatorCampaignOnboardingReturnTo(id.toUpperCase(), "12"), next);
  assert.equal(creatorCampaignReturnTo(id, "12"), `/campaigns/${id}?version=12`);
  assert.equal(creatorCampaignReturnFromOnboarding(next), `/campaigns/${id}?version=12`);
  assert.equal(resolveEmailAuthReturnTo(next), next);
  assert.equal(resolveEmailSignupReturnTo(next), next);
  assert.equal(new URL(emailAuthCallbackFailurePath(null, next), "https://cosign.invalid").searchParams.get("next"), next);
  for (const invalid of [next + "&version=13", next + "&next=https://evil.test", next + "#token=x",
    next.replace("role=creator", "role=brand"), next.replace(id, "not-a-uuid"),
    next.replace("version=12", "version=0"), next.replace("version=12", "version=2147483648")]) {
    assert.equal(resolveEmailSignupReturnTo(invalid), "/onboarding");
    assert.equal(creatorCampaignReturnFromOnboarding(invalid), null);
  }
  assert.equal(creatorCampaignReturnFromOnboarding("/onboarding?role=creator"), null);
});

test("email callback failures go to fixed, flow-specific account screens", () => {
  assert.equal(emailAuthCallbackFailurePath(null),
    "/auth?mode=signup&error=email_confirmation_link_failed");
  assert.equal(emailAuthCallbackFailurePath("recovery"),
    "/auth?mode=signin&error=password_recovery_link_failed");
  assert.equal(emailAuthCallbackErrorMessage("email_confirmation_link_failed"),
    "We couldn’t verify this link. It may have expired or already been used. Return to sign up to request a new confirmation email.");
  assert.equal(emailAuthCallbackErrorMessage("password_recovery_link_failed"),
    "We couldn’t verify this link. It may have expired or already been used. Request a new reset link to continue.");
  assert.equal(emailAuthCallbackErrorMessage("password_recovery_session_unavailable"),
    "We couldn’t verify your reset session. Request a new reset link to continue.");
  assert.equal(emailAuthCallbackErrorMessage("provider supplied description"), null);
});

test("failed signup retains the role or invitation without accepting other private destinations", () => {
  const workspace = "068b74dd-f0ad-4daf-bf2c-e7c04f6dd64e";
  const team = "/app/brand/team?workspace=" + workspace;
  for (const next of ["/onboarding?role=brand", "/onboarding?role=creator", team, "/app/support?mode=bug"]) {
    assert.equal(resolveEmailSignupReturnTo(next), next);
    assert.equal(new URL(emailAuthCallbackFailurePath(null, next), "https://cosign.invalid").searchParams.get("next"), next);
  }
  for (const next of [team + "#token=secret", team + "&other=1", "/brand/campaigns", "/app/creator/desk", "//elsewhere.test"]) {
    assert.equal(resolveEmailSignupReturnTo(next), "/onboarding");
    assert.equal(new URL(emailAuthCallbackFailurePath(null, next), "https://cosign.invalid").searchParams.has("next"), false);
  }
});

test("password recovery preserves a safe private destination on the callback and on failure", () => {
  const origin = "https://cosign.invalid";
  const id = "eaac67ae-315f-4794-8272-09cc29e4de7c";
  const destination = `/brand/campaigns/${id}?workspace=${id}#deliverables`;
  const callback = new URL(passwordRecoveryCallbackUrl(origin, destination));
  assert.equal(callback.pathname, "/auth/callback");
  assert.equal(callback.hash, "");
  assert.deepEqual([...callback.searchParams.entries()], [["flow", "recovery"], ["next", destination]]);
  for (const failure of [emailAuthCallbackFailurePath("recovery", destination),
    passwordRecoveryFailurePath("password_recovery_session_unavailable", destination)]) {
    assert.equal(new URL(failure, origin).searchParams.get("next"), destination);
  }
  for (const target of ["https://elsewhere.test", `/deals/${id}#unknown`, `/deals/${id}?token=private`,
    `/deals/${id}?redirect_to=https://elsewhere.test`, [destination, "/app"]]) {
    assert.equal(resolvePasswordRecoveryReturnTo(target), "/app");
    assert.equal(passwordRecoveryCallbackUrl(origin, target), `${origin}/auth/callback?flow=recovery`);
  }
});

test("sign-in preserves the chosen Brand workspace with a strict query shape", () => {
  const workspace = "068b74dd-f0ad-4daf-bf2c-e7c04f6dd64e";
  const destination = "/onboarding?role=brand&workspace=" + workspace;
  assert.equal(resolveEmailAuthReturnTo(destination, "/app"), destination);
  assert.equal(resolveEmailAuthReturnTo("/onboarding?workspace=" + workspace.toUpperCase(), "/app"), destination);
  assert.equal(resolveEmailAuthReturnTo("/onboarding?workspace=" + workspace + "&role=brand", "/app"), destination);
  for (const invalid of [
    destination + "&role=brand",
    destination + "&workspace=" + workspace,
    destination + "&redirect=https://elsewhere.test",
    destination + "#token=secret",
    destination.replace("role=brand", "role=creator"),
    destination.replace(workspace, "unknown"),
  ]) assert.equal(resolveEmailAuthReturnTo(invalid, "/app"), "/app");
  assert.equal(resolveEmailSignupReturnTo(destination), "/onboarding", "signup cannot claim an existing workspace");
  const signIn = new URL(emailAuthSignInHref(destination, "/app", true), "https://cosign.invalid");
  assert.equal(signIn.searchParams.get("mode"), "signin");
  assert.equal(signIn.searchParams.get("next"), destination);
  assert.equal(signIn.searchParams.get("reauth"), "1");
});

test("the same exact signed agreement link is safe for both account roles", () => {
  const destination = "/agreements/eaac67ae-315f-4794-8272-09cc29e4de7c/12";
  assert.equal(isAuthenticatedReturnPath(destination), true);
  assert.equal(resolveEmailAuthReturnTo(destination, "/app"), destination);
  const signIn = new URL(emailAuthSignInHref(destination), "https://cosign.invalid");
  assert.equal(signIn.searchParams.get("next"), destination);
  for (const invalid of [
    destination + "?workspace=anything", destination + "?next=/app", destination + "#content",
    destination.replace("/12", "/0"), destination.replace("/12", "/001"), destination.replace("/12", "/2147483648"),
    destination + "/extra", "/agreements/123/1", "/agreements",
  ]) assert.equal(resolveEmailAuthReturnTo(invalid, "/app"), "/app");
  const maxVersion = destination.replace("/12", "/2147483647");
  assert.equal(resolveEmailAuthReturnTo(maxVersion, "/app"), maxVersion);
  assert.equal(resolveEmailSignupReturnTo(destination), "/onboarding");
  const proxy = source("../src/proxy.ts");
  assert.match(proxy, /"\/agreements\/:path\*"/);
});

test("sign-in carries workspace sections for the exact matching private page", () => {
  const id = "eaac67ae-315f-4794-8272-09cc29e4de7c";
  const workspace = "068b74dd-f0ad-4daf-bf2c-e7c04f6dd64e";
  const overview = `/brand/campaigns/${id}?workspace=${workspace}`;
  const deal = `/deals/${id}`;
  const conversation = `/brand/inbox/${id}?workspace=${workspace}&dispute=${id}`;
  const cases = [
    [overview, "#deliverables"],
    [deal, "#deal-agreement"],
    [deal, "#deal-deliverables"],
    [deal, "#deal-payment"],
    [deal, "#deal-review"],
    [conversation, "#deal-completion-dispute"],
  ];
  for (const [path, section] of cases) {
    const target = path + section;
    assert.equal(emailAuthReturnToWithSection(path, section), target);
    assert.equal(resolveEmailAuthReturnTo(target, "/app"), target);
    assert.equal(new URL(emailAuthSignInHref(target), "https://cosign.invalid").searchParams.get("next"), target);
    assert.equal(resolveEmailSignupReturnTo(target), "/onboarding");
  }
  assert.equal(emailAuthReturnToWithSection(deal + "#deal-agreement", "#deal-review"), deal + "#deal-agreement");
  assert.equal(emailAuthReturnToWithSection(overview, "#deal-review"), overview);
  assert.equal(emailAuthReturnToWithSection(deal + "/messages", "#deal-agreement"), deal + "/messages");
  assert.equal(emailAuthReturnToWithSection(overview, "#token=disposable"), overview);
  assert.equal(emailAuthReturnToWithSection(`/app/brand/team?workspace=${workspace}`, "#invite=disposable"),
    `/app/brand/team?workspace=${workspace}`);
  assert.equal(emailAuthReturnToWithSection(`/brand/campaigns/${id}?next=/app`, "#deliverables"), "/onboarding");
  assert.equal(resolveEmailAuthReturnTo(overview + "#other", "/app"), "/app");
});

test("the new-password route distinguishes an expired session from a failed session check", () => {
  const recoveryPage = source("../src/app/auth/recovery/new-password/page.tsx");
  assert.match(recoveryPage,
    /if \(error\) redirect\(passwordRecoveryFailurePath\("password_recovery_session_unavailable", returnTo\)\);/);
  assert.match(recoveryPage,
    /if \(!data\.user\) redirect\(passwordRecoveryFailurePath\("password_recovery_link_failed", returnTo\)\);/);
  assert.match(recoveryPage, /const returnTo = resolvePasswordRecoveryReturnTo\(next\);/);
  const screen = source("../src/components/auth/new-password-screen.tsx");
  assert.match(screen, /const signInHref = emailAuthSignInHref\(returnTo\);/);
  assert.match(screen, /Your new password is saved\.[\s\S]*?href=\{signInHref\}>Continue/,
    "password reset continues through sign-in with the same validated destination");
});

test("Creator and Brand signup role hints use fixed onboarding destinations", () => {
  assert.equal(onboardingRoleReturnTo("creator"), "/onboarding?role=creator");
  assert.equal(onboardingRoleReturnTo("brand"), "/onboarding?role=brand");
  assert.equal(onboardingRoleReturnTo("staff"), null);
  assert.equal(resolveEmailAuthReturnTo("/onboarding?role=creator"), "/onboarding?role=creator");
  assert.equal(resolveEmailAuthReturnTo("/onboarding?role=brand"), "/onboarding?role=brand");
  assert.equal(resolveEmailAuthReturnTo("/onboarding?role=admin"), "/onboarding");
  assert.equal(isOnboardingRoleReturnPath("/onboarding?role=creator"), true);
  assert.equal(isOnboardingRoleReturnPath("/onboarding?role=admin"), false);
});

test("the callback redirects all expected link failures without exposing provider errors", () => {
  const route = source("../src/app/auth/callback/route.ts");
  const page = source("../src/app/auth/page.tsx");
  const screen = source("../src/components/auth/email-auth-screen.tsx");

  assert.match(route, /function callbackFailureResponse/);
  assert.match(route, /const requestHost = request\.headers\.get\("x-forwarded-host"\) \?\? request\.headers\.get\("host"\)/,
    "the callback should preserve the browser's incoming loopback alias");
  assert.match(route, /resolveSocialAuthOrigin\([\s\S]*?requestOrigin/,
    "callback redirects and cookies must stay on the trusted origin where PKCE began");
  assert.match(route, /new URL\(destination, callbackOrigin\)/,
    "the successful callback must return to the same approved origin");
  assert.match(route,
    /const providerReturnedError = \["error", "error_code", "error_description"\][\s\S]*?if \(flow === "oauth" && providerReturnedError\) \{\s*return callbackFailureResponse/,
    "provider cancellation and denial should return to sign-in before the current provider launch gate");
  assert.match(route,
    /if \(!callbackReady\) \{\s*if \(flow === "oauth" && \(provider === "apple" \|\| provider === "google"\)\) \{\s*return callbackFailureResponse/,
    "an in-flight social callback should fail gracefully if its provider is disabled during handoff");
  assert.match(route, /socialAuthReady\(provider\)/);
  assert.match(route, /flow === "recovery" \? passwordRecoveryReady\(\)[\s\S]*?: emailSignupReady\(\)/);
  assert.match(route, /if \(flow === "oauth" && providerReturnedError\)[\s\S]*?return callbackFailureResponse/);
  assert.match(route, /if \(!code \|\| code\.length > 512\)[\s\S]*?return callbackFailureResponse/);
  assert.match(route,
    /const \{ error \} = await supabase\.auth\.exchangeCodeForSession\([\s\S]*?if \(!error\) \{[\s\S]*?return response;[\s\S]*?return callbackFailureResponse\(flow, returnTo, callbackOrigin\);/,
    "successful code exchange completes even if optional referral attribution fails; all auth failures use the safe redirect");
  assert.match(route, /catch \{[\s\S]*?callbackFailureResponse/);
  assert.match(page, /emailAuthCallbackErrorMessage\(query\.error\)/);
  assert.match(page, /onboardingRoleReturnTo\(query\.role\)/);
  assert.match(route, /: resolveEmailSignupReturnTo\(returnTo\)/);
  assert.match(route, /emailAuthCallbackFailurePath\(flow, returnTo\)/);
  assert.match(route, /isSupportSignupReturnPath\(safeReturnTo\) && !supportTicketsPreviewReady\(\)/);
  assert.match(page, /if \(!error && data\.user && !reauthRequired && !initialError && !initialProviderError\) redirect\(returnTo\)/);
  assert.match(page, /confirmationLinkFailed=\{query\.error === "email_confirmation_link_failed"\}/);
  assert.match(screen, /initialMode === "signup" && initialError/);
  assert.match(screen, /confirmationLinkFailed=\{confirmationLinkFailed\}/);
  assert.match(screen, /mode === "signup" && signupReady && confirmationLinkFailed/);
  assert.match(screen, /services\.resendSignupConfirmation\(address, redirectTo\)/);
  assert.match(screen, /Resend confirmation email/);
  assert.match(screen, /error && <p className="email-auth__error" role="alert">\{error\}<\/p>/);
  assert.doesNotMatch(route, /error_description[^\n]*JSON/);
});
