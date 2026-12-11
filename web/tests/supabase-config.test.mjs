import assert from "node:assert/strict";
import test from "node:test";
import { getSupabaseConfig } from "../src/lib/supabase/config.ts";

test("backend configuration requires an explicit environment and matching project", () => {
  const keys = [
    "NEXT_PUBLIC_COSIGN_BACKEND_ENV",
    "NEXT_PUBLIC_SUPABASE_URL",
    "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY",
  ];
  const original = Object.fromEntries(keys.map((key) => [key, process.env[key]]));
  try {
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY = "sb_publishable_test";
    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://hecmarjdbxnconcipnxp.supabase.co";
    delete process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV;
    assert.throws(getSupabaseConfig, /configuration is missing/);

    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "development";
    assert.throws(getSupabaseConfig, /do not match/);

    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "production";
    assert.equal(getSupabaseConfig().url, "https://hecmarjdbxnconcipnxp.supabase.co");
    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://auth.join-cosign.com";
    assert.equal(getSupabaseConfig().url, "https://auth.join-cosign.com");

    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://staging-example.supabase.co";
    assert.throws(getSupabaseConfig, /do not match/);

    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "staging";
    assert.equal(getSupabaseConfig().url, "https://staging-example.supabase.co");
    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://auth-staging.join-cosign.com";
    assert.equal(getSupabaseConfig().url, "https://auth-staging.join-cosign.com");
    process.env.NEXT_PUBLIC_SUPABASE_URL = "https://auth.join-cosign.com";
    assert.throws(getSupabaseConfig, /do not match/);
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "development";
    assert.throws(getSupabaseConfig, /do not match/);

    process.env.NEXT_PUBLIC_SUPABASE_URL = "http://127.0.0.1:54321";
    assert.equal(getSupabaseConfig().url, "http://127.0.0.1:54321");

    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY = "sb_secret_test";
    assert.throws(getSupabaseConfig, /publishable key/);
  } finally {
    for (const key of keys) {
      if (original[key] === undefined) delete process.env[key];
      else process.env[key] = original[key];
    }
  }
});
