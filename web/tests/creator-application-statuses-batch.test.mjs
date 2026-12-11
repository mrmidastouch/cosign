import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { getCreatorApplicationStatuses } from "../src/lib/supabase/applications.ts";

const board = readFileSync(new URL("../src/components/board/creator-board.tsx", import.meta.url), "utf8");

test("Board resolves each signed-in Creator status against the exact campaign version", async () => {
  const campaigns = [
    { campaign_id: "campaign-a", published_version: 4 },
    { campaign_id: "campaign-b", published_version: 2 },
  ];
  let called = 0;
  const client = {
    async rpc(name, args) {
      called += 1;
      assert.equal(name, "get_creator_application_statuses");
      assert.deepEqual(args, {
        p_campaign_ids: ["campaign-a", "campaign-b"],
        p_campaign_versions: [4, 2],
      });
      return { data: [{
        campaign_id: "campaign-a",
        campaign_version: 4,
        application_id: "application-a",
        application_state: "accepted",
      }], error: null };
    },
  };

  assert.deepEqual(await getCreatorApplicationStatuses(client, campaigns), [{
    campaign_id: "campaign-a",
    campaign_version: 4,
    application_id: "application-a",
    application_state: "accepted",
  }]);
  assert.equal(called, 1);
  assert.match(board, /statuses: \(cards, expectedOwnerId\) => runWithOwnerAccess\([\s\S]*?creatorClient, expectedOwnerId,[\s\S]*?getCreatorApplicationStatuses\(ownerClient, cards\)/);
  assert.match(board, /applicationStatusLabels\[card\.creatorApplicationState\]/);
  assert.match(board, /applicationStatusConfirmed: true/);
});

test("batch lookup rejects duplicate campaign versions and out-of-request rows", async () => {
  const duplicateClient = { rpc: async () => ({ data: [], error: null }) };
  await assert.rejects(getCreatorApplicationStatuses(duplicateClient, [
    { campaign_id: "campaign-a", published_version: 1 },
    { campaign_id: "campaign-a", published_version: 1 },
  ]), /duplicates/);

  const unexpectedClient = { rpc: async () => ({ data: [{
    campaign_id: "campaign-b",
    campaign_version: 1,
    application_id: "application-b",
    application_state: "accepted",
  }], error: null }) };
  await assert.rejects(getCreatorApplicationStatuses(unexpectedClient, [
    { campaign_id: "campaign-a", published_version: 1 },
  ]), /could not be confirmed/);
});

test("empty batch skips the authenticated RPC", async () => {
  const client = { rpc: async () => assert.fail("empty lookup should not make a request") };
  assert.deepEqual(await getCreatorApplicationStatuses(client, []), []);
});
