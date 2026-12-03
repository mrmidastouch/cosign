import assert from "node:assert/strict";
import test from "node:test";
import { readPublicCampaignApplication } from "../src/lib/public-campaign-application-read.ts";

test("a stalled status does not use an empty legacy receipt to enable another application", async () => {
  let fallbackCalled = false;
  await assert.rejects(readPublicCampaignApplication(
    () => new Promise(() => {}),
    async () => { fallbackCalled = true; return null; }, 5,
  ), /board_read_timeout/);
  assert.equal(fallbackCalled, false);
});

test("the current status wins and a promptly failing status can use the legacy receipt", async () => {
  const current = { application_id: "existing", application_state: "accepted" };
  assert.deepEqual(await readPublicCampaignApplication(async () => current, async () => null, 20),
    { status: current, receipt: "existing" });
  assert.deepEqual(await readPublicCampaignApplication(async () => { throw new Error("missing RPC"); },
    async () => "legacy", 20), { status: null, receipt: "legacy" });
  await assert.rejects(readPublicCampaignApplication(async () => { throw new Error("missing RPC"); },
    () => new Promise(() => {}), 5), /board_read_timeout/);
});
