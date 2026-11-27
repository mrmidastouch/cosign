import assert from "node:assert/strict";
import test from "node:test";
import {
  getStaffNotificationDeliveryHealth,
  StaffNotificationDeliveryHealthError,
} from "../src/lib/supabase/staff-notification-delivery-health.ts";

const states = { queued: 1, sending: 0, delivered: 4, failed: 1, suppressed: 0 };
const errors = {
  provider_rejected: 0, provider_unavailable: 0, network_error: 0, rate_limited: 0,
  timeout: 1, invalid_address: 0, unknown: 0, preference_disabled: 0,
  access_revoked: 0, email_unconfirmed: 0, attempt_limit: 0,
};

function health(overrides = {}) {
  return {
    generated_at: "2026-11-06T12:00:00.000Z",
    window_start: "2026-10-30T12:00:00.000Z",
    window_days: 7,
    channels: {
      email: { states, errors },
      push: { states: { ...states, queued: 0, delivered: 0, failed: 0 }, errors: { ...errors, timeout: 0 } },
    },
    attention: { overdue_queued: 1, expired_sending_leases: 2 },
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

test("delivery-health parser preserves only bounded aggregates and calls the read-only RPC", async () => {
  const supabase = client(health());
  const result = await getStaffNotificationDeliveryHealth(supabase);
  assert.equal(result.windowDays, 7);
  assert.equal(result.channels.email.states.delivered, 4);
  assert.equal(result.channels.email.errors.timeout, 1);
  assert.equal(result.attention.expiredSendingLeases, 2);
  assert.deepEqual(supabase.calls, [{
    name: "get_staff_notification_delivery_health",
    args: undefined,
  }]);
});

test("delivery-health parser rejects malformed or privacy-expanding payloads", async () => {
  const malformed = [
    health({ window_days: 8 }),
    health({ channels: { ...health().channels, email: { ...health().channels.email, recipient: "hidden" } } }),
    health({ channels: { ...health().channels, push: { ...health().channels.push, errors: { ...errors, new_provider_error: 1 } } } }),
    health({ attention: { overdue_queued: -1, expired_sending_leases: 0 } }),
  ];
  for (const payload of malformed) {
    await assert.rejects(
      getStaffNotificationDeliveryHealth(client(payload)),
      (error) => error instanceof StaffNotificationDeliveryHealthError && error.operation === "retryable",
    );
  }
});

test("delivery-health RPC distinguishes denied Staff access from transient failures", async () => {
  await assert.rejects(
    getStaffNotificationDeliveryHealth(client(null, { code: "42501" })),
    (error) => error instanceof StaffNotificationDeliveryHealthError && error.operation === "denied",
  );
  await assert.rejects(
    getStaffNotificationDeliveryHealth(client(null, { code: "08006" })),
    (error) => error instanceof StaffNotificationDeliveryHealthError && error.operation === "retryable",
  );
});
