import assert from "node:assert/strict";
import test from "node:test";
import { accountLifecyclePreviewAllowed } from "../src/lib/account-lifecycle-preview.mjs";

const validStaging = {
  enabled: "true",
  backendEnvironment: "staging",
  siteOrigin: "https://cosign.example",
  supabaseURL: "https://uezrfdruqotvwzlzglqi.supabase.co",
};

test("account lifecycle actions require an explicit flag and trusted non-Production target", () => {
  assert.equal(accountLifecyclePreviewAllowed(validStaging), true);
  assert.equal(accountLifecyclePreviewAllowed({ ...validStaging, enabled: "false" }), false);
  assert.equal(accountLifecyclePreviewAllowed({ ...validStaging, backendEnvironment: "production" }), false);
  assert.equal(accountLifecyclePreviewAllowed({ ...validStaging, siteOrigin: "http://cosign.example" }), false);
  assert.equal(accountLifecyclePreviewAllowed({ ...validStaging, siteOrigin: "http://127.0.0.1:3100" }), false);
  assert.equal(accountLifecyclePreviewAllowed({ ...validStaging, supabaseURL: "https://hecmarjdbxnconcipnxp.supabase.co" }), false);
  assert.equal(accountLifecyclePreviewAllowed({ ...validStaging, supabaseURL: "https://other-project.supabase.co" }), false);
});

test("local account lifecycle testing supports disposable local Supabase or exact Staging RPCs", () => {
  const local = {
    enabled: "true",
    backendEnvironment: "development",
    siteOrigin: "http://127.0.0.1:3100",
    supabaseURL: "http://localhost:54321",
  };
  assert.equal(accountLifecyclePreviewAllowed(local), true);
  assert.equal(accountLifecyclePreviewAllowed({ ...local, supabaseURL: validStaging.supabaseURL }), true);
  assert.equal(accountLifecyclePreviewAllowed({ ...local, siteOrigin: validStaging.siteOrigin }), false);
  assert.equal(accountLifecyclePreviewAllowed({
    ...local,
    backendEnvironment: "staging",
    supabaseURL: validStaging.supabaseURL,
  }), false);
  assert.equal(accountLifecyclePreviewAllowed({
    ...local,
    supabaseURL: "https://hecmarjdbxnconcipnxp.supabase.co",
  }), false);
  assert.equal(accountLifecyclePreviewAllowed({
    ...local,
    supabaseURL: "https://other-project.supabase.co",
  }), false);
});
