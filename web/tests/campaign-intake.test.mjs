import assert from "node:assert/strict";
import test from "node:test";
import { applicationsOpen, campaignApplicationEntry, campaignIntakeLabel, futureApplicationDeadline } from "../src/lib/campaign-intake.ts";

const now = new Date("2026-09-25T12:00:00Z");

test("the application deadline closes intake at the same instant as the server", () => {
  assert.equal(campaignIntakeLabel("open", "2026-09-25T11:59:59Z", now), "Applications closed");
  assert.equal(campaignIntakeLabel("open", "2026-09-25T12:00:00Z", now), "Applications closed");
  assert.equal(campaignIntakeLabel("open", "2026-09-25T12:00:01Z", now), "Accepting applications");
  assert.equal(futureApplicationDeadline("2026-09-25T12:00:00Z", now), null);
  assert.equal(futureApplicationDeadline("2026-09-25T12:00:01Z", now)?.toISOString(),
    "2026-09-25T12:00:01.000Z");
  assert.equal(applicationsOpen("open", "2026-09-25T12:00:00Z", now), false);
  assert.equal(applicationsOpen("open", "2026-09-25T12:00:01Z", now), true);
});

test("manual pause and close remain visible before the deadline", () => {
  assert.equal(campaignIntakeLabel("paused", null, now), "Applications paused");
  assert.equal(campaignIntakeLabel("closed", null, now), "Applications closed");
  assert.equal(campaignIntakeLabel("open", null, now), "Accepting applications");
  assert.equal(applicationsOpen("paused", null, now), false);
  assert.equal(applicationsOpen("open", null, now), true);
});

test("closed or paused briefs do not invite new applications, while completed Creators retain their application view", () => {
  for (const intake of ["paused", "closed"]) {
    const open = applicationsOpen(intake, null, now);
    assert.equal(campaignApplicationEntry(open, false, false, false), "unavailable");
    assert.equal(campaignApplicationEntry(open, true, false, true), "unavailable");
    assert.equal(campaignApplicationEntry(open, true, true, false), "application");
  }
  const expired = applicationsOpen("open", "2026-09-25T12:00:00Z", now);
  assert.equal(campaignApplicationEntry(expired, false, false, false), "unavailable");
  assert.equal(campaignApplicationEntry(true, false, false, false), "signin");
  assert.equal(campaignApplicationEntry(true, true, false, true), "setup");
  assert.equal(campaignApplicationEntry(true, true, true, false), "application");
  assert.equal(campaignApplicationEntry(true, true, false, false), "workspace");
});
