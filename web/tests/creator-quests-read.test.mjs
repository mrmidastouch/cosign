import test from "node:test";
import assert from "node:assert/strict";
import { loadMyCreatorQuests } from "../src/lib/creator-quests.ts";

test("a stalled verified-task read reaches the unavailable state and a retry can succeed", async () => {
  assert.equal(await loadMyCreatorQuests({ rpc: () => new Promise(() => {}) }, 10), null);
  const task = { task_key: "profile_publish", title: "Publish profile", description: "Publish your profile", completed_count: 1, reward_credits: 5, repeatable: false };
  assert.deepEqual(await loadMyCreatorQuests({ rpc: async () => ({ data: [task], error: null }) }, 100), [task]);
});
