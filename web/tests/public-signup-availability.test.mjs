import assert from "node:assert/strict";
import test from "node:test";
import {
  emailSignupAvailableFromAuthSettings,
  resolvePublicPrimaryAction,
} from "../src/lib/auth-availability.mjs";

test("public signup follows both Cosign launch readiness and Supabase Auth settings", () => {
  assert.equal(emailSignupAvailableFromAuthSettings(true, {
    disable_signup: false,
    external: { email: true },
  }), true, "enabled email signup keeps Create account available");

  assert.equal(emailSignupAvailableFromAuthSettings(true, {
    disable_signup: true,
    external: { email: true },
  }), false, "disabled signup hides Create account");

  assert.equal(emailSignupAvailableFromAuthSettings(true, {
    disable_signup: false,
    external: { email: false },
  }), false, "disabled email auth hides the email signup action");

  assert.equal(emailSignupAvailableFromAuthSettings(false, {
    disable_signup: false,
    external: { email: true },
  }), false, "Supabase settings cannot bypass Cosign's launch gate");
});

test("the public primary CTA label always matches its destination", () => {
  assert.deepEqual(resolvePublicPrimaryAction(true, true, "/auth?mode=signin", "Sign in"), {
    href: "/auth?mode=signup",
    label: "Create account",
  });

  assert.deepEqual(resolvePublicPrimaryAction(false, true, "/auth?mode=signin", "Sign in"), {
    href: "/auth?mode=signin",
    label: "Sign in",
  });

  assert.deepEqual(resolvePublicPrimaryAction(false, false, "/campaigns", "Browse campaigns"), {
    href: "/campaigns",
    label: "Browse campaigns",
  }, "when auth is unavailable, the home CTA takes visitors to a working public route");

  assert.deepEqual(resolvePublicPrimaryAction(true, true, "/auth?mode=signin", "Sign in", "brand"), {
    href: "/auth?mode=signup&role=brand",
    label: "Create account",
  });

  assert.deepEqual(resolvePublicPrimaryAction(true, true, "/auth?mode=signin", "Sign in", "creator", true), {
    href: "/app",
    label: "Open workspace",
  }, "authenticated visitors can open the product directly from public pages");
});
