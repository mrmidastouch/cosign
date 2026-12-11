import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import {
  handleDailyQuestReconciliationRequest,
  isDailyQuestReconciliationTargetAllowed,
} from "../../_shared/daily-quest-reconciliation.mjs";

const workerSecret = "staging-daily-quest-worker-secret-123456";
const serviceKey = "sb_secret_staging-service-key";
const stagingURL = "https://uezrfdruqotvwzlzglqi.supabase.co";
const productionURL = "https://hecmarjdbxnconcipnxp.supabase.co";
const configured = {
  enabled: true,
  backendEnvironment: "staging",
  supabaseURL: stagingURL,
  serviceKey,
  workerSecret,
};
const configuredProduction = {
  enabled: true,
  backendEnvironment: "production",
  supabaseURL: productionURL,
  serviceKey: "sb_secret_production-service-key",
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

test("reconciliation can target only exact HTTPS Staging or Production env/host pairs", () => {
  assert.equal(isDailyQuestReconciliationTargetAllowed({
    backendEnvironment: "staging", supabaseURL: stagingURL,
  }), true);
  assert.equal(isDailyQuestReconciliationTargetAllowed({
    backendEnvironment: "production", supabaseURL: productionURL,
  }), true);
  for (const invalid of [
    { backendEnvironment: "staging", supabaseURL: productionURL },
    { backendEnvironment: "production", supabaseURL: stagingURL },
    { backendEnvironment: "staging", supabaseURL: "https://other.supabase.co" },
    { backendEnvironment: "production", supabaseURL: "https://other.supabase.co" },
    { backendEnvironment: "local", supabaseURL: stagingURL },
    { backendEnvironment: "constructor", supabaseURL: stagingURL },
    { backendEnvironment: "staging", supabaseURL: "http://uezrfdruqotvwzlzglqi.supabase.co" },
    { backendEnvironment: "production", supabaseURL: "http://hecmarjdbxnconcipnxp.supabase.co" },
    { backendEnvironment: "staging", supabaseURL: `${stagingURL}:8443` },
    { backendEnvironment: "production", supabaseURL: `${productionURL}:8443` },
    { backendEnvironment: "staging", supabaseURL: `${stagingURL}/other` },
    { backendEnvironment: "production", supabaseURL: `${productionURL}/other` },
    { backendEnvironment: "staging", supabaseURL: `https://user:pass@uezrfdruqotvwzlzglqi.supabase.co` },
    { backendEnvironment: "production", supabaseURL: `https://user:pass@hecmarjdbxnconcipnxp.supabase.co` },
  ]) assert.equal(isDailyQuestReconciliationTargetAllowed(invalid), false);
});

test("authorized Staging request calls reconciliation and aggregate health without returning account data", async () => {
  const calls = [];
  const response = await handleDailyQuestReconciliationRequest(
    authorizedRequest(), configured, async (url, options) => {
      if (url.endsWith("get_daily_quest_reconciliation_health")) return Response.json({due: 0, deferred: 0, review: 0});
      calls.push({ url, options });
      return new Response("2", { status: 200 });
    },
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true });
  assert.deepEqual(calls.map((call) => call.url), [
    `${stagingURL}/rest/v1/rpc/reconcile_daily_quest_uncaptured`,
    `${stagingURL}/rest/v1/rpc/reconcile_daily_quest_awards`,
  ]);
  for (const call of calls) {
    assert.equal(call.options.method, "POST");
    assert.equal(call.options.headers.apikey, serviceKey);
    assert.equal("Authorization" in call.options.headers, false);
    assert.equal(call.options.body, "{}");
  }
});

test("authorized Production request calls reconciliation and aggregate health without returning account data", async () => {
  const calls = [];
  const response = await handleDailyQuestReconciliationRequest(
    authorizedRequest(), configuredProduction, async (url, options) => {
      if (url.endsWith("get_daily_quest_reconciliation_health")) return Response.json({due: 0, deferred: 0, review: 0});
      calls.push({ url, options });
      return new Response("1", { status: 200 });
    },
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true });
  assert.deepEqual(calls.map((call) => call.url), [
    `${productionURL}/rest/v1/rpc/reconcile_daily_quest_uncaptured`,
    `${productionURL}/rest/v1/rpc/reconcile_daily_quest_awards`,
  ]);
  for (const call of calls) {
    assert.equal(call.options.method, "POST");
    assert.equal(call.options.headers.apikey, configuredProduction.serviceKey);
    assert.equal("Authorization" in call.options.headers, false);
    assert.equal(call.options.body, "{}");
  }
});

test("worker rejects browser origins, missing auth, and disabled or misconfigured targets", async () => {
  const originResponse = await handleDailyQuestReconciliationRequest(
    authorizedRequest({ Origin: "https://attacker.example" }), configured,
    async () => { throw new Error("must not call RPC"); },
  );
  assert.equal(originResponse.status, 403);

  const missingAuth = await handleDailyQuestReconciliationRequest(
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
    const response = await handleDailyQuestReconciliationRequest(
      authorizedRequest(), { ...configured, ...overrides },
      async () => { throw new Error("must not call RPC"); },
    );
    assert.equal(response.status, 503);
  }
});

test("RPC errors are returned as a generic failure without exposing the body", async () => {
  const response = await handleDailyQuestReconciliationRequest(
    authorizedRequest(), configured,
    async () => new Response("sensitive database detail", { status: 500 }),
  );
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "reconciliation_unavailable" });
});

test("malformed recovery counts fail the job before it can report healthy", async () => {
  for (const bad of ["null", "-1", "101", '"2"', "not json"]) {
    for (const badCall of ["reconcile_daily_quest_uncaptured", "reconcile_daily_quest_awards"]) {
      const calls = [];
      const response = await handleDailyQuestReconciliationRequest(authorizedRequest(), configured,
        async (url) => {
          calls.push(url);
          return url.endsWith(badCall) ? new Response(bad)
            : url.endsWith("get_daily_quest_reconciliation_health") ? Response.json({due: 0, deferred: 0, review: 0})
            : new Response("0");
        });
      assert.equal(response.status, 503);
      assert.deepEqual(await response.json(), {error: "reconciliation_unavailable"});
      assert.equal(calls.some((url) => url.endsWith("get_daily_quest_reconciliation_health")), false);
      if (badCall === "reconcile_daily_quest_uncaptured") {
        assert.equal(calls.some((url) => url.endsWith("reconcile_daily_quest_awards")), false);
      }
    }
  }
});

test("a full bounded batch is accepted when the queue is clear", async () => {
  const response = await handleDailyQuestReconciliationRequest(authorizedRequest(), configured,
    async (url) => url.endsWith("get_daily_quest_reconciliation_health")
      ? Response.json({due: 0, deferred: 0, review: 0}) : Response.json(100));
  assert.equal(response.status, 200);
});

test("daily workflow stays disabled by default and calls only the pinned Staging worker", async () => {
  const workflow = await readFile(
    new URL("../../../../.github/workflows/staging-daily-quest-reconciliation.yml", import.meta.url),
    "utf8",
  );
  assert.match(workflow, /cron:\s*["']\*\/15 \* \* \* \*["']/);
  assert.match(workflow, /vars\.COSIGN_STAGING_DAILY_QUEST_RECONCILIATION_ENABLED\s*==\s*'true'/);
  assert.match(workflow, /secrets\.COSIGN_DAILY_QUEST_RECONCILIATION_WORKER_SECRET/);
  assert.match(workflow, /workerSecret\.length < 32/);
  assert.match(workflow, /https:\/\/uezrfdruqotvwzlzglqi\.supabase\.co\/functions\/v1\/daily-quest-reconciliation/);
  assert.doesNotMatch(workflow, /hecmarjdbxnconcipnxp|SUPABASE_SERVICE_ROLE_KEY|sb_secret_/);
});

test("unresolved aggregate health fails the job without exposing queue data", async () => {
  for (const counts of [{due: 1, deferred: 0, review: 0}, {due: 0, deferred: 1, review: 0}, {due: 0, deferred: 0, review: 1}]) {
    const response = await handleDailyQuestReconciliationRequest(authorizedRequest(), configured,
      async (url) => url.endsWith("get_daily_quest_reconciliation_health") ? Response.json(counts) : new Response("0"));
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), {error: "reconciliation_pending"});
  }
});
