import assert from "node:assert/strict";
import test from "node:test";
import {
  findStaffAccessIdentity,
  listStaffAccess,
  setStaffAccess,
  StaffAccessManagementError,
  staffAccessCapabilities,
} from "../src/lib/supabase/staff-access-management.ts";

const actorId = "61000000-0000-0000-0000-000000000001";
const subjectId = "62000000-0000-0000-0000-000000000001";
const requestId = "63000000-0000-0000-0000-000000000001";
const grantedAt = "2026-11-07T15:00:00.000Z";

function fakeClient(response) {
  const calls = [];
  return {
    calls,
    rpc: async (name, args) => {
      calls.push({ name, args });
      return typeof response === "function" ? response(name, args) : response;
    },
  };
}

function row(overrides = {}) {
  return {
    user_id: subjectId,
    email: "staff@example.test",
    active: true,
    capabilities: ["support_tickets:review"],
    granted_at: grantedAt,
    revoked_at: null,
    ...overrides,
  };
}

test("staff list keeps only validated, bounded rows from the protected RPC", async () => {
  const client = fakeClient({ data: [row()], error: null });
  assert.deepEqual(await listStaffAccess(client), [row()]);
  assert.deepEqual(client.calls, [{ name: "list_cosign_staff_access", args: undefined }]);

  client.rpc = async () => ({ data: [row(), row()], error: null });
  await assert.rejects(listStaffAccess(client), (error) =>
    error instanceof StaffAccessManagementError && error.operation === "retryable");
});

test("staff list rejects unknown capabilities rather than hiding them during edits", async () => {
  const client = fakeClient({
    data: [row({ capabilities: ["support_tickets:review", "future:permission"] })], error: null,
  });
  await assert.rejects(listStaffAccess(client), (error) =>
    error instanceof StaffAccessManagementError && error.operation === "retryable");
});

test("confirmed-account lookup normalizes email and never returns account details beyond the identity", async () => {
  const client = fakeClient({
    data: [{ user_id: subjectId, email: "staff@example.test", private_metadata: "ignored" }], error: null,
  });
  assert.deepEqual(await findStaffAccessIdentity(client, " Staff@Example.Test "), {
    user_id: subjectId, email: "staff@example.test",
  });
  assert.deepEqual(client.calls, [{
    name: "find_cosign_account_for_staff_access", args: { p_email: "staff@example.test" },
  }]);

  client.rpc = async () => ({ data: [], error: null });
  assert.equal(await findStaffAccessIdentity(client, "absent@example.test"), null);
});

test("invalid email and unexpected lookup identities are rejected without leaking provider errors", async () => {
  const client = fakeClient({ data: [], error: null });
  await assert.rejects(findStaffAccessIdentity(client, "not-an-email"), (error) =>
    error instanceof StaffAccessManagementError && error.operation === "invalid");
  assert.equal(client.calls.length, 0);

  client.rpc = async () => ({
    data: [{ user_id: subjectId, email: "someone-else@example.test" }], error: null,
  });
  await assert.rejects(findStaffAccessIdentity(client, "staff@example.test"), (error) =>
    error instanceof StaffAccessManagementError && error.operation === "retryable");
});

test("access writes sort the complete permission set and bind an idempotent request ID", async () => {
  const capabilities = ["support_tickets:review", "staff_access:manage"];
  const client = fakeClient({
    data: [{ user_id: subjectId, active: true, capabilities: [...capabilities].sort() }], error: null,
  });
  await setStaffAccess(client, { userId: subjectId, active: true, capabilities, requestId });
  assert.deepEqual(client.calls, [{
    name: "set_cosign_staff_access",
    args: {
      p_subject_user_id: subjectId,
      p_active: true,
      p_capabilities: [...capabilities].sort(),
      p_request_id: requestId,
    },
  }]);
});

test("invalid access writes are rejected before RPC and revocation sends an empty capability set", async () => {
  const client = fakeClient({
    data: [{ user_id: subjectId, active: false, capabilities: [] }], error: null,
  });
  await assert.rejects(setStaffAccess(client, {
    userId: subjectId, active: true, capabilities: [], requestId,
  }), (error) => error instanceof StaffAccessManagementError && error.operation === "invalid");
  await assert.rejects(setStaffAccess(client, {
    userId: subjectId, active: true, capabilities: ["unknown:permission"], requestId,
  }), (error) => error instanceof StaffAccessManagementError && error.operation === "invalid");
  assert.equal(client.calls.length, 0);

  await setStaffAccess(client, { userId: subjectId, active: false, capabilities: [], requestId });
  assert.deepEqual(client.calls[0].args.p_capabilities, []);
  assert.deepEqual(staffAccessCapabilities.map(({ id }) => id).sort(), [
    "account_deletion:review", "account_lookup:read", "audit_trail:read",
    "campaign_deals:investigate", "creator_safety_reports:review",
    "integration_health:read", "notification_delivery:read", "product_analytics:read",
    "referral_program:review", "staff_access:manage", "support_tickets:review",
  ]);
});

test("authorization errors stay generic and do not expose database details", async () => {
  const client = fakeClient({
    data: null, error: { code: "42501", message: "private database and user details" },
  });
  await assert.rejects(listStaffAccess(client), (error) =>
    error instanceof StaffAccessManagementError
      && error.operation === "denied"
      && !error.message.includes("private database"));
});
