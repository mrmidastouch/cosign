import test from "node:test";
import assert from "node:assert/strict";
import {
  loadMyCreatorProgression,
  parseCreatorProgression,
} from "../src/lib/creator-progression.ts";

const unconfigured = {
  credits_balance: 0,
  rank_configured: false,
  current_rank_key: null,
  current_rank_name: null,
  current_rank_credits: null,
  next_rank_key: null,
  next_rank_name: null,
  next_rank_credits: null,
  credits_to_next_rank: null,
  milestones_completed: 0,
  milestones_total: 0,
  private_campaign_access: false,
};

test("accepts the explicit unconfigured state without inventing a rank", () => {
  assert.deepEqual(parseCreatorProgression([unconfigured]), unconfigured);
});

test("accepts a server-derived balance and configured rank path", () => {
  const row = {
    ...unconfigured,
    credits_balance: 125,
    rank_configured: true,
    current_rank_key: "builder",
    current_rank_name: "Builder",
    current_rank_credits: 100,
    next_rank_key: "leader",
    next_rank_name: "Leader",
    next_rank_credits: 250,
    credits_to_next_rank: 125,
    milestones_completed: 1,
    milestones_total: 3,
  };
  assert.deepEqual(parseCreatorProgression([row]), row);
});

test("accepts a starting rank when no earned milestones are configured", () => {
  const row = { ...unconfigured, rank_configured: true, current_rank_key: "starter",
    current_rank_name: "Starter", current_rank_credits: 0 };
  assert.deepEqual(parseCreatorProgression([row]), row);
  assert.equal(parseCreatorProgression([{ ...row, current_rank_credits: 1, credits_balance: 1 }]), null);
  assert.equal(parseCreatorProgression([{ ...row, next_rank_key: "rising", next_rank_name: "Rising",
    next_rank_credits: 250, credits_to_next_rank: 250 }]), null);
});

test("rejects malformed balances and ambiguous RPC results", () => {
  assert.equal(parseCreatorProgression([{ ...unconfigured, credits_balance: -1 }]), null);
  assert.equal(parseCreatorProgression([{ ...unconfigured, credits_balance: Number.MAX_SAFE_INTEGER + 1 }]), null);
  assert.equal(parseCreatorProgression([unconfigured, unconfigured]), null);
  assert.equal(parseCreatorProgression([{ ...unconfigured, private_campaign_access: true }]), null);
});

test("rejects rank snapshots whose names, thresholds, and remaining credits disagree", () => {
  const configured = {
    ...unconfigured,
    credits_balance: 125,
    rank_configured: true,
    current_rank_key: "builder",
    current_rank_name: "Builder",
    current_rank_credits: 100,
    next_rank_key: "leader",
    next_rank_name: "Leader",
    next_rank_credits: 250,
    credits_to_next_rank: 125,
    milestones_completed: 1,
    milestones_total: 3,
  };
  assert.equal(parseCreatorProgression([{ ...unconfigured, current_rank_name: "Ghost" }]), null);
  assert.equal(parseCreatorProgression([{ ...configured, credits_to_next_rank: 99 }]), null);
  assert.equal(parseCreatorProgression([{ ...configured, current_rank_credits: 200 }]), null);
  assert.equal(parseCreatorProgression([{ ...configured, milestones_total: 0 }]), null);
});

test("returns the trusted single-row result and treats missing RPC as unavailable", async () => {
  const loaded = await loadMyCreatorProgression({
    rpc: async (name) => ({ data: name === "get_my_creator_progression" ? [unconfigured] : null, error: null }),
  });
  const unavailable = await loadMyCreatorProgression({
    rpc: async () => ({ data: null, error: new Error("function not found") }),
  });
  assert.deepEqual(loaded, unconfigured);
  assert.equal(unavailable, null);
});
