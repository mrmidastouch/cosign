import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { applyApplicantStateToList } from "../src/lib/brand-applicant-list-state.ts";

const submitted = { application_id: "app-1", application_state: "submitted" };
const underReview = { application_id: "app-1", application_state: "under_review" };

test("confirmed decisions remove rows that no longer match the active status filter", () => {
  assert.deepEqual(applyApplicantStateToList([underReview], "app-1", "accepted", "under_review"), []);
  assert.deepEqual(applyApplicantStateToList([underReview], "app-1", "passed", "under_review"), []);
  assert.deepEqual(applyApplicantStateToList([underReview], "app-1", "accepted", "to_review"), []);
  assert.deepEqual(applyApplicantStateToList([submitted], "app-1", "passed", "to_review"), []);
});

test("a transition remains visible only when its new state still matches the selected filter", () => {
  assert.deepEqual(applyApplicantStateToList([submitted], "app-1", "under_review", "to_review"), [
    { ...submitted, application_state: "under_review" },
  ]);
  assert.deepEqual(applyApplicantStateToList([submitted], "app-1", "under_review", "all"), [
    { ...submitted, application_state: "under_review" },
  ]);
});

test("decisions leave unrelated rows untouched and the review screen uses the shared projection", async () => {
  const other = { application_id: "app-2", application_state: "under_review" };
  assert.deepEqual(applyApplicantStateToList([underReview, other], "app-1", "accepted", "under_review"), [other]);
  const screen = await readFile(new URL("../src/components/brand/brand-applicants.tsx", import.meta.url), "utf8");
  assert.equal((screen.match(/applyApplicantStateToList\(/g) ?? []).length, 3,
    "review, pass, and accept all keep the visible list consistent with its filter");
});
