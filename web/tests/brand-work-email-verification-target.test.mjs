import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
  brandWorkEmailVerificationTargetAllowed,
  requestBrandWorkEmailVerification,
  BrandWorkEmailVerificationError,
} from "../src/lib/supabase/brand-work-email-verification.ts";

const gateSource = readFileSync(new URL("../src/lib/onboarding-preview-gate.ts", import.meta.url), "utf8");

test("Brand work-email verification allows only the canonical Staging URL", () => {
  const canonical = "https://uezrfdruqotvwzlzglqi.supabase.co";
  assert.equal(brandWorkEmailVerificationTargetAllowed("staging", canonical), true);

  for (const url of [
    "https://hecmarjdbxnconcipnxp.supabase.co",
    "https://other-project.supabase.co",
    "https://uezrfdruqotvwzlzglqi.supabase.co/",
    "https://uezrfdruqotvwzlzglqi.supabase.co/rest/v1",
    "https://uezrfdruqotvwzlzglqi.supabase.co:443",
    "https://user:password@uezrfdruqotvwzlzglqi.supabase.co",
    "https://@uezrfdruqotvwzlzglqi.supabase.co",
    "https://uezrfdruqotvwzlzglqi.supabase.co?",
    "https://uezrfdruqotvwzlzglqi.supabase.co#",
    "http://uezrfdruqotvwzlzglqi.supabase.co",
  ]) {
    assert.equal(brandWorkEmailVerificationTargetAllowed("staging", url), false, url);
  }
});

test("development accepts only root local Supabase URLs on port 54321", () => {
  for (const url of [
    "http://localhost:54321",
    "http://localhost:54321/",
    "https://localhost:54321",
    "http://127.0.0.1:54321",
    "https://127.0.0.1:54321/",
  ]) {
    assert.equal(brandWorkEmailVerificationTargetAllowed("development", url), true, url);
  }

  for (const url of [
    "http://localhost",
    "http://localhost:5432",
    "http://127.0.0.1:8000",
    "http://localhost:54321/rest/v1",
    "http://localhost:54321/?project=other",
    "http://localhost:54321#fragment",
    "http://user:password@localhost:54321",
    "http://@localhost:54321",
    "ftp://localhost:54321",
    "https://other-project.supabase.co",
    "https://hecmarjdbxnconcipnxp.supabase.co",
    "http://localhost:54321?",
    "http://localhost:54321#",
    "https://uezrfdruqotvwzlzglqi.supabase.co",
  ]) {
    assert.equal(brandWorkEmailVerificationTargetAllowed("development", url), false, url);
  }
});

test("production and unsupported environments are always rejected", () => {
  assert.equal(brandWorkEmailVerificationTargetAllowed(
    "production",
    "https://hecmarjdbxnconcipnxp.supabase.co",
  ), false);
  assert.equal(brandWorkEmailVerificationTargetAllowed("test", "http://localhost:54321"), false);
  assert.equal(brandWorkEmailVerificationTargetAllowed(undefined, "http://localhost:54321"), false);
});

test("the UI preview gate and function invocation share the strict target check", async () => {
  assert.match(gateSource,
    /NEXT_PUBLIC_COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW !== "true"/,
    "the server preview gate must keep the feature flag required");
  assert.match(gateSource,
    /brandWorkEmailVerificationTargetAllowed\([\s\S]*?config\.url,/,
    "the server preview gate must validate the configured Supabase URL");
  assert.match(gateSource,
    /!\["development", "staging"\]\.includes\(process\.env\.NEXT_PUBLIC_COSIGN_BACKEND_ENV \?\? ""\)/,
    "the server preview gate must reject Production before opening the preview");

  const original = {
    env: process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
    flag: process.env.NEXT_PUBLIC_COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW,
    url: process.env.NEXT_PUBLIC_SUPABASE_URL,
  };
  let invocationCount = 0;
  const client = {
    functions: {
      async invoke() {
        invocationCount += 1;
        return { data: { status: "sent", expires_in_seconds: 900 }, error: null };
      },
    },
  };

  try {
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "development";
    process.env.NEXT_PUBLIC_COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW = "true";
    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://other-project.supabase.co";
    await assert.rejects(
      requestBrandWorkEmailVerification(client, "brand-profile"),
      (error) => error instanceof BrandWorkEmailVerificationError && error.code === "provider_not_configured",
    );
    assert.equal(invocationCount, 0);

    process.env.NEXT_PUBLIC_SUPABASE_URL = "http://localhost:54321";
    process.env.NEXT_PUBLIC_COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW = "false";
    await assert.rejects(
      requestBrandWorkEmailVerification(client, "brand-profile"),
      (error) => error instanceof BrandWorkEmailVerificationError && error.code === "provider_not_configured",
    );
    assert.equal(invocationCount, 0, "the feature flag must gate local development too");

    process.env.NEXT_PUBLIC_COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW = "true";
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "production";
    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://hecmarjdbxnconcipnxp.supabase.co";
    await assert.rejects(
      requestBrandWorkEmailVerification(client, "brand-profile"),
      (error) => error instanceof BrandWorkEmailVerificationError && error.code === "provider_not_configured",
    );
    assert.equal(invocationCount, 0);

    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "staging";
    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://uezrfdruqotvwzlzglqi.supabase.co";
    await requestBrandWorkEmailVerification(client, "brand-profile");
    assert.equal(invocationCount, 1);
  } finally {
    if (original.env === undefined) delete process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
    else process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = original.env;
    if (original.flag === undefined) delete process.env.NEXT_PUBLIC_COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW;
    else process.env.NEXT_PUBLIC_COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW = original.flag;
    if (original.url === undefined) delete process.env.NEXT_PUBLIC_SUPABASE_URL;
    else process.env.NEXT_PUBLIC_SUPABASE_URL = original.url;
  }
});
