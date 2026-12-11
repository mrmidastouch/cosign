import assert from "node:assert/strict";
import test from "node:test";
import {
  getStaffIntegrationJobHealth,
  StaffIntegrationJobHealthError,
} from "../src/lib/supabase/staff-integration-job-health.ts";

const oauthStates = { pending: 0, processing: 0, completed: 0, failed: 0, cancelled: 0 };
const oauthErrors = {
  provider_denied: 0, token_exchange_failed: 0, identity_verification_failed: 0,
  identity_unavailable: 0, scope_unavailable: 0, connection_store_failed: 0, unknown: 0,
};
const syncStates = { never_synced: 0, syncing: 0, ready: 0, unavailable: 0 };
const syncErrors = {
  provider_unavailable: 0, permission_revoked: 0, token_expired: 0, provider_error: 0, unknown: 0,
};

function provider(overrides = {}) {
  return {
    oauth: {
      states: { ...oauthStates },
      errors: { ...oauthErrors },
      attention: { expired_pending: 0, stale_processing: 0 },
      ...overrides.oauth,
    },
    sync: {
      states: { ...syncStates },
      errors: { ...syncErrors },
      stale_syncing: 0,
      ...overrides.sync,
    },
  };
}

function health(overrides = {}) {
  return {
    generated_at: "2026-11-06T12:00:00.000Z",
    window_start: "2026-10-30T12:00:00.000Z",
    window_days: 7,
    providers: {
      tiktok: provider(),
      instagram: provider(),
      youtube: provider(),
    },
    ...overrides,
  };
}

function client(data, error = null) {
  const calls = [];
  return { calls, rpc: async (name, args) => {
    calls.push({ name, args });
    return { data, error };
  } };
}

test("integration-health parser preserves provider aggregates and uses the read-only RPC", async () => {
  const payload = health();
  payload.providers.tiktok.oauth.states.failed = 2;
  payload.providers.tiktok.oauth.errors.unknown = 1;
  payload.providers.instagram.sync.stale_syncing = 1;
  const supabase = client(payload);
  const result = await getStaffIntegrationJobHealth(supabase);
  assert.equal(result.providers.tiktok.oauth.states.failed, 2);
  assert.equal(result.providers.tiktok.oauth.errors.unknown, 1);
  assert.equal(result.providers.instagram.sync.staleSyncing, 1);
  assert.deepEqual(supabase.calls, [{ name: "get_staff_integration_job_health", args: undefined }]);
});

test("integration-health parser rejects extra identity fields, missing provider data, and malformed counts", async () => {
  const malformed = [
    health({ providers: { ...health().providers, tiktok: { ...provider(), creator_user_id: "private" } } }),
    health({ providers: { ...health().providers, instagram: undefined } }),
    health({ providers: { ...health().providers, youtube: provider({
      sync: { states: { ...syncStates, ready: -1 } },
    }) } }),
    health({ window_days: 30 }),
  ];
  for (const payload of malformed) {
    await assert.rejects(
      getStaffIntegrationJobHealth(client(payload)),
      (error) => error instanceof StaffIntegrationJobHealthError && error.operation === "retryable",
    );
  }
});

test("integration-health RPC distinguishes denied Staff access from transient failures", async () => {
  await assert.rejects(
    getStaffIntegrationJobHealth(client(null, { code: "42501" })),
    (error) => error instanceof StaffIntegrationJobHealthError && error.operation === "denied",
  );
  await assert.rejects(
    getStaffIntegrationJobHealth(client(null, { code: "08006" })),
    (error) => error instanceof StaffIntegrationJobHealthError && error.operation === "retryable",
  );
});
