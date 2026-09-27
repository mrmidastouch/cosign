import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { accountlessDemoPreviewReady } from "../src/lib/accountless-demo-preview.ts";

const source = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("the accountless website demo is disabled unless its exact opt-in flag is true", () => {
  const original = process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW;
  try {
    delete process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW;
    assert.equal(accountlessDemoPreviewReady(), false);
    process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW = "false";
    assert.equal(accountlessDemoPreviewReady(), false);
    process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW = "true";
    assert.equal(accountlessDemoPreviewReady(), true);
    process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW = "TRUE";
    assert.equal(accountlessDemoPreviewReady(), false);
  } finally {
    if (original === undefined) delete process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW;
    else process.env.COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW = original;
  }
});

test("the route, public navigation, and sign-in screen all honor the demo opt-in", () => {
  const demoPage = source("../src/app/demo/page.tsx");
  const publicShell = source("../src/components/public-shell.tsx");
  const authPage = source("../src/app/auth/page.tsx");
  const authScreen = source("../src/components/auth/email-auth-screen.tsx");

  assert.match(demoPage, /if \(!accountlessDemoPreviewReady\(\)\) notFound\(\)/);
  assert.match(publicShell, /accountlessDemoPreviewReady\(\)[\s\S]*?\/demo/);
  assert.match(authPage, /const accountlessPreviewReady = accountlessDemoPreviewReady\(\)/);
  assert.match(authPage, /accountlessPreviewReady=\{accountlessPreviewReady\}/);
  assert.equal(
    authScreen.match(/accountlessPreviewReady && <Link className="email-auth__demo-link"/g)?.length,
    2,
    "welcome and signup-gate links are both conditional",
  );
});
