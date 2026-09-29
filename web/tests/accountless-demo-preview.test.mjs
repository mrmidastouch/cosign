import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { accountlessDemoPreviewReady } from "../src/lib/accountless-demo-preview.ts";

const source = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("the accountless website demo is disabled unless its exact opt-in flag is true", () => {
  const keys = [
    "COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW",
    "NEXT_PUBLIC_COSIGN_BACKEND_ENV",
    "NODE_ENV",
  ];
  const original = Object.fromEntries(keys.map((key) => [key, process.env[key]]));
  try {
    process.env.NODE_ENV = "development";
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "development";
    delete process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW;
    assert.equal(accountlessDemoPreviewReady(), false);
    process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW = "false";
    assert.equal(accountlessDemoPreviewReady(), false);
    process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW = "true";
    assert.equal(accountlessDemoPreviewReady(), true);
    process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW = "TRUE";
    assert.equal(accountlessDemoPreviewReady(), false);
    process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW = "true";
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "production";
    assert.equal(accountlessDemoPreviewReady(), true,
      "local read-only previews must remain available when the dev backend setting is production");
    process.env.NODE_ENV = "production";
    assert.equal(accountlessDemoPreviewReady(), false, "production web builds must never expose the accountless tour");
  } finally {
    for (const key of keys) {
      if (original[key] === undefined) delete process.env[key];
      else process.env[key] = original[key];
    }
  }
});

test("the route, public navigation, and sign-in screen all honor the demo opt-in", () => {
  const demoPage = source("../src/app/demo/page.tsx");
  const publicShell = source("../src/components/public-shell.tsx");
  const authPage = source("../src/app/auth/page.tsx");
  const authScreen = source("../src/components/auth/email-auth-screen.tsx");

  assert.match(demoPage, /if \(!accountlessDemoPreviewReady\(\)\) notFound\(\)/);
  assert.match(publicShell, /accountlessDemoPreviewReady\(\)[\s\S]*?\/demo/);
  assert.match(publicShell, /<Link className="site-nav__auth" href="\/auth\?mode=signin">Sign in<\/Link>/,
    "the public header keeps a direct sign-in path");
  assert.match(publicShell, /<Link className="site-nav__auth site-nav__auth--primary" href="\/auth\?mode=signup">Create account<\/Link>/,
    "the public header keeps a direct account-creation path even while signup is gated");
  assert.match(authPage, /const accountlessPreviewReady = accountlessDemoPreviewReady\(\)/);
  assert.match(authPage, /accountlessPreviewReady=\{accountlessPreviewReady\}/);
  assert.equal(
    authScreen.match(/accountlessPreviewReady && <Link className="email-auth__demo-link"/g)?.length,
    2,
    "welcome and signup-gate links are both conditional",
  );
});
