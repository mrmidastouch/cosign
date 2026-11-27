import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { resolvePublicPrimaryAction } from "../src/lib/auth-availability.mjs";
import { resolveEmailSignupReturnTo } from "../src/lib/supabase/email-auth-routing.mjs";

const source = async (path) => readFile(new URL(path, import.meta.url), "utf8");

test("Creator and Brand public signup retain their role through confirmation and onboarding", async () => {
  const [creators, brands, shell, auth, screen, authLibrary, callback, onboardingPage, onboardingStart] = await Promise.all([
    source("../src/app/creators/page.tsx"),
    source("../src/app/brands/page.tsx"),
    source("../src/components/public-shell.tsx"),
    source("../src/app/auth/page.tsx"),
    source("../src/components/auth/email-auth-screen.tsx"),
    source("../src/lib/supabase/email-auth.ts"),
    source("../src/app/auth/callback/route.ts"),
    source("../src/app/onboarding/page.tsx"),
    source("../src/components/onboarding/onboarding-start.tsx"),
  ]);

  assert.match(creators, /<PublicPrimaryAction[^>]*signupRole="creator"/);
  assert.match(brands, /<PublicPrimaryAction[^>]*signupRole="brand"/);
  assert.match((await source("../src/app/page.tsx")), /fallbackHref="\/campaigns" fallbackLabel="Browse campaigns"/,
    "the homepage CTA stays useful before public auth is enabled");
  assert.match(creators, /fallbackHref="\/campaigns" fallbackLabel="Browse campaigns"/,
    "Creators can browse published briefs without creating an account first");
  assert.match(brands, /fallbackHref="\/how-it-works" fallbackLabel="See how it works"/,
    "Brands get a useful path while account access is unavailable");
  assert.match(shell, /resolvePublicPrimaryAction\(/,
    "the generic homepage action goes straight to auth without another marketing step");
  assert.deepEqual(resolvePublicPrimaryAction(true, true, "/auth?mode=signin", "Sign in"), {
    href: "/auth?mode=signup", label: "Create account",
  });
  assert.deepEqual(resolvePublicPrimaryAction(true, true, "/auth?mode=signin", "Sign in", "creator"), {
    href: "/auth?mode=signup&role=creator", label: "Create account",
  });
  assert.deepEqual(resolvePublicPrimaryAction(true, true, "/auth?mode=signin", "Sign in", "brand"), {
    href: "/auth?mode=signup&role=brand", label: "Create account",
  });
  assert.match(auth, /onboardingRoleReturnTo\(query\.role\)/);
  assert.match(screen, /const signupReturnTo = resolveEmailSignupReturnTo\(returnTo\)[\s\S]*?callback\.searchParams\.set\("next", signupReturnTo\)/,
    "email confirmation carries the validated role destination");
  assert.match(authLibrary, /resolveEmailSignupReturnTo\(value\) === value/,
    "Supabase confirmation URLs validate the role return target");
  assert.match(callback, /: resolveEmailSignupReturnTo\(returnTo\)/);
  for (const role of ["creator", "brand"]) {
    const next = "/onboarding?role=" + role;
    assert.equal(resolveEmailSignupReturnTo(next), next);
  }
  assert.match(onboardingPage, /query\.role === "creator" \|\| query\.role === "brand"/);
  assert.match(onboardingStart, /else if \(identities\.role === "unassigned" && initialRole\) \{[\s\S]*?await chooseRole\(initialRole\)/);
  assert.match(onboardingStart, /if \(identities\.role === "conflict"\)[\s\S]*?else if \(identities\.role === "creator"[\s\S]*?else if \(identities\.role === "brand"/,
    "existing and conflicting server identities are resolved before a signup preference");
});
