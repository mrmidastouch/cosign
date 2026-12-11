import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import {
  handleProductAnalyticsRetentionRequest,
  isAnalyticsRetentionTargetAllowed,
} from "../../_shared/product-analytics-retention.mjs";

const workerSecret = "staging-analytics-retention-worker-secret-123456";
const serviceKey = "sb_secret_staging-service-key";
const stagingURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const configured = {
  enabled: true,
  backendEnvironment: "staging",
  supabaseURL: stagingURL,
  serviceKey,
  workerSecret,
};

function authorizedRequest(overrides = {}) {
  return new Request("https://worker.example/run", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${workerSecret}`,
      ...overrides,
    },
    body: "{}",
  });
}

test("retention can target only the exact HTTPS Staging project", () => {
  assert.equal(isAnalyticsRetentionTargetAllowed({
    backendEnvironment: "staging", supabaseURL: stagingURL,
  }), true);
  for (const invalid of [
    { backendEnvironment: "production", supabaseURL: "https://hecmarjdbxnconcipnxp.supabase.co" },
    { backendEnvironment: "staging", supabaseURL: "https://other.supabase.co" },
    { backendEnvironment: "staging", supabaseURL: "http://uezrfdruqotvwzlzglqi.supabase.co" },
    { backendEnvironment: "staging", supabaseURL: `${stagingURL}:8443` },
    { backendEnvironment: "staging", supabaseURL: `${stagingURL}/other` },
    { backendEnvironment: "staging", supabaseURL: `https://user:pass@uezrfdruqotvwzlzglqi.supabase.co` },
  ]) assert.equal(isAnalyticsRetentionTargetAllowed(invalid), false);
});

test("authorized Staging request calls only the pruning RPC and returns no event data", async () => {
  let call;
  const response = await handleProductAnalyticsRetentionRequest(
    authorizedRequest(), configured, async (url, options) => {
      call = { url, options };
      return new Response("123", { status: 200 });
    },
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true });
  assert.equal(call.url, `${stagingURL}/rest/v1/rpc/prune_product_analytics_events`);
  assert.equal(call.options.method, "POST");
  assert.equal(call.options.headers.apikey, serviceKey);
  assert.equal("Authorization" in call.options.headers, false);
  assert.equal(call.options.body, "{}");
});

test("worker rejects browser origins, missing auth, and disabled or misconfigured targets", async () => {
  const originResponse = await handleProductAnalyticsRetentionRequest(
    authorizedRequest({ Origin: "https://attacker.example" }), configured,
    async () => { throw new Error("must not call RPC"); },
  );
  assert.equal(originResponse.status, 403);

  const missingAuth = await handleProductAnalyticsRetentionRequest(
    new Request("https://worker.example/run", { method: "POST", body: "{}" }),
    configured,
    async () => { throw new Error("must not call RPC"); },
  );
  assert.equal(missingAuth.status, 401);

  for (const overrides of [
    { enabled: false },
    { backendEnvironment: "production" },
    { supabaseURL: "https://hecmarjdbxnconcipnxp.supabase.co" },
    { serviceKey: null },
  ]) {
    const response = await handleProductAnalyticsRetentionRequest(
      authorizedRequest(), { ...configured, ...overrides },
      async () => { throw new Error("must not call RPC"); },
    );
    assert.equal(response.status, 503);
  }
});

test("RPC errors are returned as a generic failure without exposing the body", async () => {
  const response = await handleProductAnalyticsRetentionRequest(
    authorizedRequest(), configured,
    async () => new Response("sensitive database detail", { status: 500 }),
  );
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "retention_unavailable" });
});

test("daily workflow stays disabled by default and calls only the pinned Staging worker", async () => {
  const workflow = await readFile(
    new URL("../../../../.github/workflows/staging-product-analytics-retention.yml", import.meta.url),
    "utf8",
  );
  assert.match(workflow, /cron:\s*["']23 4 \* \* \*["']/);
  assert.match(workflow, /vars\.COSIGN_STAGING_PRODUCT_ANALYTICS_RETENTION_ENABLED\s*==\s*'true'/);
  assert.match(workflow, /secrets\.COSIGN_ANALYTICS_RETENTION_WORKER_SECRET/);
  assert.match(workflow, /workerSecret\.length < 32/);
  assert.match(workflow, /https:\/\/uezrfdruqotvwzlzglqi\.supabase\.co\/functions\/v1\/product-analytics-retention/);
  assert.doesNotMatch(workflow, /hecmarjdbxnconcipnxp|SUPABASE_SERVICE_ROLE_KEY|sb_secret_/);
});
