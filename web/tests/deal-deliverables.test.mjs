import assert from "node:assert/strict";
import { test } from "node:test";
import {
  approveDealDeliverable, beginDealDeliverableReview, listDealDeliverables,
  normalizeHttpsLink, requestDealDeliverableRevision, submitDealDeliverableLink,
} from "../src/lib/supabase/deal-deliverables.ts";

const dealId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const itemId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const requestId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
const submissionRequestId = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";

function row(overrides = {}) {
  return {
    deliverable_id: itemId,
    campaign_item_id: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
    item_position: 1, title: "Product demo", instructions: "Show it in use.",
    state: "submitted", current_version: 1, workflow_open: true,
    reviewed_version: null, review_started_at: null,
    current_url: "https://creator.example/video",
    current_request_id: submissionRequestId,
    current_submitted_at: "2026-09-25T12:00:00.000Z",
    current_submitted_by_me: true,
    submission_history: [{
      version: 1, url: "https://creator.example/video",
      request_id: submissionRequestId,
      submitted_at: "2026-09-25T12:00:00.000Z", submitted_by_me: true,
    }],
    review_history: [],
    ...overrides,
  };
}
function client(data, error = null) {
  const calls = [];
  return { calls, rpc: async (...args) => { calls.push(args); return { data, error }; } };
}

test("normalizes usable HTTPS links without embedded credentials", () => {
  assert.equal(normalizeHttpsLink(" https://creator.example/video "), "https://creator.example/video");
  assert.equal(normalizeHttpsLink("https://creator.example"), "https://creator.example/");
  assert.equal(normalizeHttpsLink("https://a.co"), "https://a.co/");
  assert.equal(normalizeHttpsLink("https://a.c"), null);
  assert.equal(normalizeHttpsLink("http://creator.example/video"), null);
  assert.equal(normalizeHttpsLink("javascript:alert(1)"), null);
  assert.equal(normalizeHttpsLink("https://user:secret@creator.example/video"), null);
  assert.equal(normalizeHttpsLink("https://"), null);
});

test("lists a validated deal-pinned deliverable page", async () => {
  const rpc = client([row()]);
  const result = await listDealDeliverables(rpc, dealId.toUpperCase());
  assert.equal(result[0].state, "submitted");
  assert.equal(result[0].current_request_id, submissionRequestId);
  assert.equal(rpc.calls[0][0], "list_deal_deliverables");
  assert.equal(rpc.calls[0][1].p_deal_id, dealId);
});

test("rejects malformed identifiers, rows, URLs, and service failures", async () => {
  await assert.rejects(listDealDeliverables(client([]), "invalid"), /Invalid deal ID/);
  await assert.rejects(listDealDeliverables(client([row({ state: "unknown" })]), dealId),
    /not confirmed/);
  await assert.rejects(listDealDeliverables(client([row({ workflow_open: "yes" })]), dealId),
    /not confirmed/);
  await assert.rejects(listDealDeliverables(client([row({
    submission_history: [{ ...row().submission_history[0], url: "javascript:alert(1)" }],
  })]), dealId), /not confirmed/);
  await assert.rejects(listDealDeliverables(client(null, new Error("offline")), dealId), /offline/);
});

test("submits with the exact idempotency request and validates the server result", async () => {
  const rpc = client([{ deliverable_id: itemId, state: "submitted", current_version: 1 }]);
  const result = await submitDealDeliverableLink(rpc, {
    dealId, deliverableId: itemId, expectedVersion: 0,
    requestId, url: " https://creator.example/video ",
  });
  assert.equal(result.current_version, 1);
  assert.equal(rpc.calls[0][0], "submit_deal_deliverable_link");
  assert.equal(rpc.calls[0][1].p_url, "https://creator.example/video");
  assert.equal(rpc.calls[0][1].p_request_id, requestId);
  assert.throws(() => submitDealDeliverableLink(client([]), {
    dealId, deliverableId: itemId, expectedVersion: 0, requestId,
    url: "http://creator.example/video",
  }), /valid HTTPS/);
  await assert.rejects(submitDealDeliverableLink(client([{
    deliverable_id: itemId, state: "approved", current_version: 1,
  }]), {
    dealId, deliverableId: itemId, expectedVersion: 0, requestId,
    url: "https://creator.example/video",
  }), /not confirmed/);
});

test("supports revised submissions and maps Brand review actions", async () => {
  const resubmit = client([{
    deliverable_id: itemId, state: "resubmitted", current_version: 3,
  }]);
  await submitDealDeliverableLink(resubmit, {
    dealId, deliverableId: itemId, expectedVersion: 2,
    requestId, url: "https://creator.example/revised",
  });
  assert.equal(resubmit.calls[0][1].p_expected_version, 2);

  const begin = client([{ deliverable_id: itemId, state: "in_review", current_version: 2 }]);
  await beginDealDeliverableReview(begin, {
    dealId, deliverableId: itemId, expectedVersion: 2, requestId,
  });
  assert.equal(begin.calls[0][0], "begin_deal_deliverable_review");
  const revision = client([{ deliverable_id: itemId, state: "revision_requested", current_version: 2 }]);
  await requestDealDeliverableRevision(revision, {
    dealId, deliverableId: itemId, expectedVersion: 2, requestId,
    feedback: "  Show the product label. ",
  });
  assert.equal(revision.calls[0][0], "request_deal_deliverable_revision");
  assert.equal(revision.calls[0][1].p_feedback, "Show the product label.");
  const approval = client([{ deliverable_id: itemId, state: "approved", current_version: 2 }]);
  await approveDealDeliverable(approval, {
    dealId, deliverableId: itemId, expectedVersion: 2, requestId,
  });
  assert.equal(approval.calls[0][0], "approve_deal_deliverable");
});

test("rejects unsuccessful and unconfirmed server actions", async () => {
  await assert.rejects(beginDealDeliverableReview(client([{
    deliverable_id: itemId, state: "approved", current_version: 2,
  }]), { dealId, deliverableId: itemId, expectedVersion: 2, requestId }), /not confirmed/);
  await assert.rejects(requestDealDeliverableRevision(client([]), {
    dealId, deliverableId: itemId, expectedVersion: 2, requestId, feedback: "Fix it",
  }), /not confirmed/);
  await assert.rejects(approveDealDeliverable(client(null, new Error("network")), {
    dealId, deliverableId: itemId, expectedVersion: 2, requestId,
  }), /network/);
});
