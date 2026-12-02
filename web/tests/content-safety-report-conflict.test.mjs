import assert from "node:assert/strict";
import test from "node:test";
import { submitContentSafetyReport } from "../src/lib/supabase/content-safety-reports.ts";

const id = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const target = { kind: "campaign", id, version: 2 };
const input = { requestId: id, category: "spam", details: "Synthetic report" };

test("a stale report or absent migration never falls back to the legacy writer", async () => {
  for (const error of [
    { code: "P0001", message: "content_report_campaign_changed" },
    { code: "PGRST202", message: "function not found" },
  ]) {
    const calls = [];
    const client = { rpc: async (name, args) => { calls.push([name, args]); return { data: null, error }; } };
    await assert.rejects(submitContentSafetyReport(client, target, input), (cause) => cause === error);
    assert.deepEqual(calls, [["submit_content_safety_report_web", {
      p_kind: "campaign", p_content_id: id, p_context_id: null, p_version: 2,
      p_category: "spam", p_details: "Synthetic report", p_request_id: id,
    }]]);
  }
});
