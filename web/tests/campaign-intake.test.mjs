import assert from "node:assert/strict";
import test from "node:test";
import { campaignIntakeLabel, futureApplicationDeadline } from "../src/lib/campaign-intake.ts";

const now = new Date("2026-09-25T12:00:00Z");

test("the application deadline closes intake at the same instant as the server", () => {
  assert.equal(campaignIntakeLabel("open", "2026-09-25T11:59:59Z", now), "Applications closed");
  assert.equal(campaignIntakeLabel("open", "2026-09-25T12:00:00Z", now), "Applications closed");
  assert.equal(campaignIntakeLabel("open", "2026-09-25T12:00:01Z", now), "Accepting applications");
  assert.equal(futureApplicationDeadline("2026-09-25T12:00:00Z", now), null);
  assert.equal(futureApplicationDeadline("2026-09-25T12:00:01Z", now)?.toISOString(),
    "2026-09-25T12:00:01.000Z");
});

test("manual pause and close remain visible before the deadline", () => {
  assert.equal(campaignIntakeLabel("paused", null, now), "Applications paused");
  assert.equal(campaignIntakeLabel("closed", null, now), "Applications closed");
  assert.equal(campaignIntakeLabel("open", null, now), "Accepting applications");
});
