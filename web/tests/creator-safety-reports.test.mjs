import assert from "node:assert/strict";
import test from "node:test";
import {
  CreatorSafetyReportError,
  listCreatorSafetyReports,
  transitionCreatorSafetyReport,
} from "../src/lib/supabase/creator-safety-reports.ts";

const reportId = "61000000-0000-0000-0000-000000000001";
const requestId = "62000000-0000-0000-0000-000000000001";
const timestamp = "2026-09-25T12:00:00.000Z";
const report = (overrides = {}) => ({
  report_id: reportId,
  reporter_handle: "reporting_creator",
  target_handle: "reported_creator",
  category: "harassment",
  details: "A private report detail",
  state: "open",
  version: 1,
  created_at: timestamp,
  ...overrides,
});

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

test("report queue requests a bounded page and returns only validated fields", async () => {
  const rows = Array.from({ length: 26 }, (_, index) => report({
    report_id: "61000000-0000-0000-0000-" + String(index + 1).padStart(12, "0"),
    provider_account_id: "must-not-reach-the-queue",
  }));
  const client = fakeClient({ data: rows, error: null });
  const page = await listCreatorSafetyReports(client, "open");
  assert.equal(page.reports.length, 25);
  assert.equal(page.hasMore, true);
  assert.deepEqual(page.nextCursor, {
    created_at: timestamp,
    report_id: "61000000-0000-0000-0000-000000000025",
  });
  assert.equal("provider_account_id" in page.reports[0], false);
  assert.deepEqual(client.calls, [{
    name: "list_creator_safety_reports",
    args: { p_state: "open", p_before_at: null, p_before_id: null, p_limit: 26 },
  }]);
});

test("report queue rejects malformed rows, duplicate IDs, and invalid cursors", async () => {
  const client = fakeClient({ data: [report({ category: "unknown" })], error: null });
  await assert.rejects(listCreatorSafetyReports(client, "all"), /unavailable/i);
  client.rpc = async () => ({ data: [report(), report()], error: null });
  await assert.rejects(listCreatorSafetyReports(client, "open"), /unavailable/i);
  await assert.rejects(listCreatorSafetyReports(client, "open", {
    report_id: "bad", created_at: timestamp,
  }), (error) => error instanceof CreatorSafetyReportError && error.operation === "invalid");
  client.rpc = async (name, args) => {
    assert.equal(name, "list_creator_safety_reports");
    assert.deepEqual(args, {
      p_state: "all", p_before_at: timestamp, p_before_id: reportId, p_limit: 26,
    });
    return { data: [report()], error: null };
  };
  const page = await listCreatorSafetyReports(client, "all", {
    report_id: reportId, created_at: timestamp,
  });
  assert.equal(page.reports.length, 1);
  assert.equal(page.hasMore, false);
});

test("non-staff read errors map to the unavailable state without leaking details", async () => {
  const client = fakeClient({ data: null, error: { code: "42501", message: "private error" } });
  await assert.rejects(listCreatorSafetyReports(client, "open"),
    (error) => error instanceof CreatorSafetyReportError
      && error.operation === "unavailable"
      && !error.message.includes("private error"));
});

test("report triage pins exact identity, version, state, and retry key", async () => {
  const client = fakeClient({ data: [{ state: "reviewing", version: 2 }], error: null });
  const result = await transitionCreatorSafetyReport(client, {
    reportId, expectedVersion: 1, nextState: "reviewing", requestId,
  });
  assert.deepEqual(result, { state: "reviewing", version: 2 });
  assert.deepEqual(client.calls, [{
    name: "transition_creator_safety_report",
    args: {
      p_report_id: reportId,
      p_expected_version: 1,
      p_next_state: "reviewing",
      p_request_id: requestId,
    },
  }]);
});

test("stale report triage is surfaced as a refresh conflict", async () => {
  const client = fakeClient({ data: null, error: { code: "40001" } });
  await assert.rejects(transitionCreatorSafetyReport(client, {
    reportId, expectedVersion: 1, nextState: "resolved", requestId,
  }), (error) => error instanceof CreatorSafetyReportError && error.operation === "conflict");
});

test("invalid report actions do not reach the server", async () => {
  const client = fakeClient({ data: [{ state: "resolved", version: 2 }], error: null });
  await assert.rejects(transitionCreatorSafetyReport(client, {
    reportId, expectedVersion: 0, nextState: "resolved", requestId,
  }), (error) => error instanceof CreatorSafetyReportError && error.operation === "invalid");
  assert.equal(client.calls.length, 0);
  client.rpc = async () => ({ data: [{ state: "banned", version: 2 }], error: null });
  await assert.rejects(transitionCreatorSafetyReport(client, {
    reportId, expectedVersion: 1, nextState: "resolved", requestId,
  }), /check its status/i);
});
