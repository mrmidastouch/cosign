import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { accountRoleAllowsSection, resolveAccountRole } from "../src/lib/supabase/account-role.ts";

test("signup identity selects exactly one account section", () => {
  assert.equal(resolveAccountRole(true, false), "creator");
  assert.equal(resolveAccountRole(false, true), "brand");
  assert.equal(resolveAccountRole(false, false), "unassigned");
  assert.equal(resolveAccountRole(true, true), "conflict");
  assert.equal(resolveAccountRole(false, false, true), "staff");
  assert.equal(resolveAccountRole(true, false, true), "conflict");
  assert.equal(resolveAccountRole(false, true, true), "conflict");
});

test("regular account roles cannot enter the other section or a dual-role route", () => {
  assert.equal(accountRoleAllowsSection("creator", "creator"), true);
  assert.equal(accountRoleAllowsSection("creator", "brand"), false);
  assert.equal(accountRoleAllowsSection("brand", "creator"), false);
  assert.equal(accountRoleAllowsSection("brand", "brand"), true);
  assert.equal(accountRoleAllowsSection("conflict", "creator"), false);
  assert.equal(accountRoleAllowsSection("conflict", "brand"), false);
  assert.equal(accountRoleAllowsSection("staff", "creator"), true);
  assert.equal(accountRoleAllowsSection("staff", "brand"), true);
});

test("every private Creator and Brand route tree uses the server-side account-role gate", () => {
  const routes = [
    ["../src/app/app/creator/layout.tsx", 'requireAccountSection("creator")'],
    ["../src/app/board/layout.tsx", 'requireAccountSection("creator")'],
    ["../src/app/deals/layout.tsx", 'requireAccountSection("creator")'],
    ["../src/app/notifications/layout.tsx", 'requireAccountSection("creator")'],
    ["../src/app/app/brand/layout.tsx", 'requireAccountSection("brand")'],
    ["../src/app/brand/layout.tsx", 'requireAccountSection("brand")'],
    ["../src/app/settings/notifications/page.tsx", "requireAccountSection(role)"],
  ];
  for (const [route, guard] of routes) {
    const source = readFileSync(fileURLToPath(new URL(route, import.meta.url)), "utf8");
    assert.ok(source.includes(guard), `${route} must call ${guard}`);
  }

  const guard = readFileSync(fileURLToPath(new URL(
    "../src/lib/supabase/require-account-section.ts", import.meta.url,
  )), "utf8");
  const signInRedirect = readFileSync(fileURLToPath(new URL(
    "../src/lib/supabase/redirect-to-sign-in.ts", import.meta.url,
  )), "utf8");
  const proxy = readFileSync(fileURLToPath(new URL("../src/proxy.ts", import.meta.url)), "utf8");
  assert.match(guard, /redirectToSignIn\(\)/);
  assert.match(signInRedirect, /x-cosign-auth-return-to/);
  assert.match(signInRedirect, /emailAuthSignInHref/);
  assert.match(proxy, /isAuthenticatedReturnPath\(request\.nextUrl\.pathname\)/);
  assert.match(proxy, /request\.headers\.set\([\s\S]*?x-cosign-auth-return-to/);
  for (const route of ["/app/:path*", "/board/:path*", "/brand/:path*", "/deals/:path*", "/notifications/:path*"]) {
    assert.ok(proxy.includes(route), `Supabase session proxy must cover ${route}`);
  }
  for (const route of [
    "../src/app/onboarding/page.tsx",
    "../src/app/settings/appearance/page.tsx",
    "../src/app/staff/reports/page.tsx",
    "../src/app/staff/support/page.tsx",
    "../src/app/app/support/page.tsx",
    "../src/app/app/creator/community/page.tsx",
    "../src/app/app/creator/community/friends/[profileId]/analytics/page.tsx",
    "../src/app/app/creator/community/friends/[profileId]/messages/page.tsx",
    "../src/app/app/creator/community/friends/[profileId]/page.tsx",
    "../src/app/app/creator/desk/page.tsx",
    "../src/app/app/creator/office/page.tsx",
    "../src/app/app/creator/office/quests/page.tsx",
    "../src/app/app/creator/office/rank-path/page.tsx",
    "../src/app/app/creator/office/wallet/page.tsx",
    "../src/app/app/creator/profile/accounts/page.tsx",
    "../src/app/app/creator/profile/edit/page.tsx",
    "../src/app/app/creator/training/page.tsx",
    "../src/app/app/brand/billing/page.tsx",
    "../src/app/app/brand/desk/page.tsx",
    "../src/app/app/brand/profile/edit/page.tsx",
  ]) {
    const page = readFileSync(fileURLToPath(new URL(route, import.meta.url)), "utf8");
    assert.match(page, /redirectToSignIn/,
      `${route} must preserve its safe return destination when signed out`);
  }

  const passwordRecovery = readFileSync(fileURLToPath(new URL(
    "../src/app/auth/recovery/new-password/page.tsx", import.meta.url,
  )), "utf8");
  assert.match(passwordRecovery,
    /if \(error\) redirect\(passwordRecoveryFailurePath\("password_recovery_session_unavailable", returnTo\)\);/,
    "an unavailable recovery session must return to sign-in with a clear error state");
  assert.match(passwordRecovery,
    /if \(!data\.user\) redirect\(passwordRecoveryFailurePath\("password_recovery_link_failed", returnTo\)\);/,
    "an expired recovery link must return to sign-in with a clear error state");

  const signOutControl = readFileSync(fileURLToPath(new URL(
    "../src/components/auth/sign-out-control.tsx", import.meta.url,
  )), "utf8");
  assert.match(signOutControl, /destination: "\/auth\?mode=signin" \| "\/"/);
  const onboarding = readFileSync(fileURLToPath(new URL(
    "../src/app/onboarding/page.tsx", import.meta.url,
  )), "utf8");
  assert.match(onboarding, /emailSignInReady\(\) \? "\/auth\?mode=signin"/);

  for (const sourcePath of ["../src/components/auth/new-password-screen.tsx"]) {
    const source = readFileSync(fileURLToPath(new URL(sourcePath, import.meta.url)), "utf8");
    assert.match(source, /const signInHref = emailAuthSignInHref\(returnTo\);[\s\S]*?href=\{signInHref\}/,
      `${sourcePath} must open sign-in without replaying the introduction`);
  }
});
