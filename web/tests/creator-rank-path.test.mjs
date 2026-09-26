import test from "node:test";
import assert from "node:assert/strict";
import {
  loadMyCreatorRankPath,
  parseCreatorRankPath,
} from "../src/lib/creator-rank-path.ts";

const empty = {
  credits_balance: 0,
  private_campaign_access: false,
  rank_path: [],
};

const configured = {
  credits_balance: 125,
  private_campaign_access: false,
  rank_path: [
    { rank_key: "base", display_name: "Base", credits_required: 0, sort_order: 1, private_campaign_access: false },
    { rank_key: "builder", display_name: "Builder", credits_required: 100, sort_order: 2, private_campaign_access: false },
    { rank_key: "leader", display_name: "Leader", credits_required: 250, sort_order: 3, private_campaign_access: true },
  ],
};

test("accepts an honest empty configuration without seeding ranks", () => {
  assert.deepEqual(parseCreatorRankPath([empty]), {
    ...empty,
    rank_path: [],
  });
});

test("derives current, earned, and upcoming states from verified credits", () => {
  const result = parseCreatorRankPath([configured]);
  assert.deepEqual(result?.rank_path.map(({ rank_key, status }) => [rank_key, status]), [
    ["base", "earned"], ["builder", "current"], ["leader", "upcoming"],
  ]);
});

test("accepts private campaign access only when the current configured milestone grants it", () => {
  const result = parseCreatorRankPath([{
    ...configured,
    credits_balance: 250,
    private_campaign_access: true,
  }]);
  assert.equal(result?.private_campaign_access, true);
  assert.equal(result?.rank_path.at(-1)?.status, "current");
  assert.equal(parseCreatorRankPath([{ ...configured, private_campaign_access: true }]), null);
});

test("rejects malformed, duplicated, unsafe, or out-of-order server values", () => {
  assert.equal(parseCreatorRankPath([{ ...empty, credits_balance: Number.MAX_SAFE_INTEGER + 1 }]), null);
  assert.equal(parseCreatorRankPath([{ ...configured, rank_path: [
    ...configured.rank_path,
    configured.rank_path[1],
  ] }]), null);
  assert.equal(parseCreatorRankPath([{ ...configured, rank_path: [
    configured.rank_path[1], configured.rank_path[0], configured.rank_path[2],
  ] }]), null);
  assert.equal(parseCreatorRankPath([{ ...configured, rank_path: [
    { ...configured.rank_path[0], display_name: "  " },
  ] }]), null);
  assert.equal(parseCreatorRankPath([empty, empty]), null);
});

test("loads the authenticated RPC result and treats transport errors as unavailable", async () => {
  const loaded = await loadMyCreatorRankPath({
    rpc: async (name) => ({ data: name === "get_my_creator_rank_path" ? [empty] : null, error: null }),
  });
  const unavailable = await loadMyCreatorRankPath({
    rpc: async () => ({ data: null, error: new Error("RPC unavailable") }),
  });
  assert.deepEqual(loaded, { ...empty, rank_path: [] });
  assert.equal(unavailable, null);
});
