import assert from "node:assert/strict";
import { test } from "node:test";
import {
  buildContractInstallments, installmentDate, installmentDraftFromSaved, validContractInstallments,
} from "../src/lib/contract-payment-plan.ts";

const clip = { deliverable_id: "11111111-1111-4111-8111-111111111111", title: "Clip" };
const caption = { deliverable_id: "22222222-2222-4222-8222-222222222222", title: "Caption" };
const draft = {
  firstDate: "2028-01-31",
  rows: [
    { amount: "60.00", deliverableIds: [clip.deliverable_id] },
    { amount: "65.01", deliverableIds: [clip.deliverable_id, caption.deliverable_id] },
  ],
};

test("contract installments use the original UTC date for every monthly cadence", () => {
  assert.equal(installmentDate("2028-01-31", 2, "monthly"), "2028-02-29");
  assert.equal(installmentDate("2028-01-31", 3, "monthly"), "2028-03-31");
  assert.equal(installmentDate("2027-01-31", 2, "monthly"), "2027-02-28");
  assert.equal(installmentDate("2028-02-01", 2, "biweekly"), "2028-02-15");
  assert.equal(installmentDate("2028-02-31", 1, "weekly"), null);
});

test("contract installments preserve minor units and cover only pinned work", () => {
  const plan = buildContractInstallments(draft, "monthly", "USD");
  assert.deepEqual(plan.map((row) => [row.amount_minor, row.due_on]),
    [[6000, "2028-01-31"], [6501, "2028-02-29"]]);
  assert.deepEqual(installmentDraftFromSaved(plan, "USD"), draft);
  assert.equal(validContractInstallments(plan, "monthly", 12501, [clip, caption]), true);
  assert.equal(validContractInstallments(plan, "monthly", 12500, [clip, caption]), false);
  assert.equal(validContractInstallments(plan, "monthly", 12501, [clip]), false);
  assert.equal(validContractInstallments(plan, "weekly", 12501, [clip, caption]), false);
  assert.equal(buildContractInstallments({ ...draft, rows: [
    { ...draft.rows[0], deliverableIds: [clip.deliverable_id, clip.deliverable_id] }, draft.rows[1],
  ] }, "monthly", "USD"), null);
  assert.equal(buildContractInstallments(draft, "monthly", "JPY"), null);
});
