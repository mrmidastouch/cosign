import assert from "node:assert/strict";
import test from "node:test";
import {
  canReadStaffAuditEvents, listStaffAuditEvents,
  StaffAuditTrailError,
} from "../src/lib/supabase/staff-audit-trail.ts";

const actor = "61000000-0000-0000-0000-000000000001";
const subject = "62000000-0000-0000-0000-000000000001";
const request = "63000000-0000-0000-0000-000000000001";
const timestamp = "2026-11-05T12:00:00.000Z";

function event(eventId, overrides = {}) {
  return {
    event_id: String(eventId),
    occurred_at: timestamp,
    actor_user_id: actor,
    action: "campaign_published",
    subject_type: "campaign",
    subject_id: subject,
    request_id: request,
    details: { private_message: "must never reach the view" },
    ...overrides,
  };
}

function fakeClient(response) {
  const calls = [];
  return {
    calls,
    rpc: async (name, args) => {
      calls.push({ name, args });
      return response;
    },
  };
}

test("audit reader requests a bounded page and projects only approved fields", async () => {
  const rows = Array.from({ length: 26 }, (_, index) => event(100 - index));
  const client = fakeClient({ data: rows, error: null });
  const page = await listStaffAuditEvents(client, {
    beforeId: null,
    action: "campaign_published",
    subjectType: "campaign",
  });
  assert.equal(page.events.length, 25);
  assert.equal(page.hasMore, true);
  assert.equal(page.nextBeforeId, "76");
  assert.deepEqual(Object.keys(page.events[0]).sort(), [
    "action", "actor_user_id", "event_id", "occurred_at", "request_id", "subject_id", "subject_type",
  ]);
  assert.equal("details" in page.events[0], false);
  assert.deepEqual(client.calls, [{
    name: "list_staff_audit_events",
    args: {
      p_before_id: null,
      p_action: "campaign_published",
      p_subject_type: "campaign",
      p_limit: 26,
    },
  }]);
});

test("audit reader rejects malformed rows and duplicate IDs", async () => {
  const client = fakeClient({ data: [event(100, { actor_user_id: "invalid" })], error: null });
  await assert.rejects(listStaffAuditEvents(client, {
    beforeId: null, action: null, subjectType: null,
  }), (error) => error instanceof StaffAuditTrailError && error.operation === "retryable");
  client.rpc = async () => ({ data: [event(100), event(100)], error: null });
  await assert.rejects(listStaffAuditEvents(client, {
    beforeId: null, action: null, subjectType: null,
  }), (error) => error instanceof StaffAuditTrailError && error.operation === "retryable");
});

test("audit reader validates filters and bigint cursors before calling RPC", async () => {
  const client = fakeClient({ data: [], error: null });
  for (const input of [
    { beforeId: "0", action: null, subjectType: null },
    { beforeId: "9223372036854775808", action: null, subjectType: null },
    { beforeId: null, action: "wildcard%", subjectType: null },
    { beforeId: null, action: null, subjectType: "not allowed" },
  ]) {
    await assert.rejects(listStaffAuditEvents(client, input),
      (error) => error instanceof StaffAuditTrailError && error.operation === "invalid");
  }
  assert.equal(client.calls.length, 0);
});

test("audit access errors are safe and do not reveal database messages", async () => {
  const client = fakeClient({ data: null, error: { code: "42501", message: "private database detail" } });
  await assert.rejects(listStaffAuditEvents(client, {
    beforeId: null, action: null, subjectType: null,
  }), (error) => error instanceof StaffAuditTrailError
      && error.operation === "denied"
      && !error.message.includes("private database detail"));
});

test("the audit access probe separates explicit denial from an older backend or a failed read", async () => {
  const allowed = fakeClient({ data: true, error: null });
  assert.equal(await canReadStaffAuditEvents(allowed), true);
  assert.deepEqual(allowed.calls, [{ name: "can_read_staff_audit_events", args: undefined }]);
  for (const [data, code, expected] of [
    [false, null, false], [null, "42501", false], [null, "PGRST202", null], [null, "42883", null],
  ]) {
    assert.equal(await canReadStaffAuditEvents(fakeClient({ data, error: code && { code } })), expected);
  }
  for (const response of [{ data: "true" }, { error: { code: "57014" } }]) {
    await assert.rejects(canReadStaffAuditEvents(fakeClient(response)), { operation: "retryable" });
  }
});
