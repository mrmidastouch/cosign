import assert from "node:assert/strict";
import test from "node:test";

import {
  accountLifecycleEnvironmentAllowed,
  accountLifecycleErrorResponse,
  configuredAccountLifecycleOrigin,
  parseAccountLifecycleBody,
} from "../../_shared/account-lifecycle.mjs";

const requestID = "00000000-0000-0000-0000-000000000001";

test("accepts only supported actions and valid request identifiers", () => {
  assert.deepEqual(parseAccountLifecycleBody({ action: "deletion-status" }), {
    action: "deletion-status",
  });
  assert.deepEqual(parseAccountLifecycleBody({ action: "export", request_id: requestID }), {
    action: "export",
    request_id: requestID,
  });
  assert.equal(parseAccountLifecycleBody({ action: "export", request_id: "bad" }), null);
  assert.equal(parseAccountLifecycleBody({ action: "export", request_id: requestID, owner_user_id: "other-user" }), null);
  assert.equal(parseAccountLifecycleBody({ action: "deletion-status", debug: true }), null);
  assert.equal(parseAccountLifecycleBody({ action: "delete-now", request_id: requestID }), null);
  assert.equal(parseAccountLifecycleBody(null), null);
});

test("deletion confirmation requires the exact phrase before reaching the RPC", () => {
  assert.equal(parseAccountLifecycleBody({
    action: "confirm-deletion",
    request_id: requestID,
    confirmation: "delete my account",
  }), null);
  assert.deepEqual(parseAccountLifecycleBody({
    action: "confirm-deletion",
    request_id: requestID,
    confirmation: "DELETE MY COSIGN ACCOUNT",
  }), {
    action: "confirm-deletion",
    request_id: requestID,
    confirmation: "DELETE MY COSIGN ACCOUNT",
  });
});

test("origin parsing rejects credentials, paths, query strings, and insecure public origins", () => {
  assert.equal(configuredAccountLifecycleOrigin("https://app.example.test/"), "https://app.example.test");
  assert.equal(configuredAccountLifecycleOrigin("http://localhost:3100/"), "http://localhost:3100");
  assert.equal(configuredAccountLifecycleOrigin("http://app.example.test/"), null);
  assert.equal(configuredAccountLifecycleOrigin("https://app.example.test/path"), null);
  assert.equal(configuredAccountLifecycleOrigin("https://user:secret@app.example.test/"), null);
});

test("feature stays disabled except staging or local development and never on Production", () => {
  assert.equal(accountLifecycleEnvironmentAllowed({
    backendEnvironment: "staging",
    siteOrigin: "https://staging.example.test",
    supabaseURL: "https://uezrfdruqotvwzlzglqi.supabase.co",
    featureEnabled: "true",
  }), true);
  assert.equal(accountLifecycleEnvironmentAllowed({
    backendEnvironment: "development",
    siteOrigin: "http://localhost:3100",
    supabaseURL: "http://127.0.0.1:54321",
    featureEnabled: "true",
  }), true);
  assert.equal(accountLifecycleEnvironmentAllowed({
    backendEnvironment: "staging",
    siteOrigin: "https://staging.example.test",
    supabaseURL: "https://hecmarjdbxnconcipnxp.supabase.co",
    featureEnabled: "true",
  }), false);
  assert.equal(accountLifecycleEnvironmentAllowed({
    backendEnvironment: "production",
    siteOrigin: "https://app.example.test",
    supabaseURL: "https://other-project.supabase.co",
    featureEnabled: "true",
  }), false);
  assert.equal(accountLifecycleEnvironmentAllowed({
    backendEnvironment: "staging",
    siteOrigin: "https://staging.example.test",
    supabaseURL: "https://uezrfdruqotvwzlzglqi.supabase.co",
    featureEnabled: "false",
  }), false);
  assert.equal(accountLifecycleEnvironmentAllowed({
    backendEnvironment: "staging",
    siteOrigin: "https://staging.example.test",
    supabaseURL: "https://other-project.supabase.co",
    featureEnabled: "true",
  }), false);
  assert.equal(accountLifecycleEnvironmentAllowed({
    backendEnvironment: "staging",
    siteOrigin: "https://staging.example.test",
    supabaseURL: "http://uezrfdruqotvwzlzglqi.supabase.co",
    featureEnabled: "true",
  }), false);
  assert.equal(accountLifecycleEnvironmentAllowed({
    backendEnvironment: "staging",
    siteOrigin: "http://localhost:3100",
    supabaseURL: "https://uezrfdruqotvwzlzglqi.supabase.co",
    featureEnabled: "true",
  }), false);
});

test("maps expected lifecycle errors to safe client statuses", () => {
  assert.deepEqual(accountLifecycleErrorResponse("account_deletion_reauthentication_required"), {
    code: "reauthentication_required",
    status: 403,
  });
  assert.deepEqual(accountLifecycleErrorResponse("active_deletion_request_exists"), {
    code: "active_request_exists",
    status: 409,
  });
  assert.deepEqual(accountLifecycleErrorResponse("unexpected sql detail"), {
    code: "account_lifecycle_unavailable",
    status: 503,
  });
  assert.deepEqual(accountLifecycleErrorResponse("export_request_unavailable"), {
    code: "request_unavailable",
    status: 404,
  });
});
