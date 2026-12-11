import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const source = (name) => readFileSync(new URL(`../src/components/onboarding/${name}.tsx`, import.meta.url), "utf8");
const business = source("brand-business-step");
const intent = source("brand-intent-step");
const review = source("brand-review-step");
const workspace = source("brand-workspace-choice");

test("Brand setup uses short, distinct headings without redundant workspace copy", () => {
  assert.match(business, /<h1 id="brand-business-title">Business details<\/h1>/);
  assert.match(intent, /<h1 id="brand-intent-title">Campaign preferences<\/h1>/);
  assert.match(review, /<h1 id="brand-review-title">Review setup<\/h1>/);
  assert.match(workspace, /<h1 id="brand-workspace-title">Choose a workspace<\/h1>/);
  assert.doesNotMatch(workspace, /brand-business__intro/);
  assert.doesNotMatch(`${business}\n${intent}\n${review}\n${workspace}`, /One shared workspace|Creators and brands work together here/i);
});

test("Brand work-email verification and review actions remain clear and gated", () => {
  assert.match(business, /id="brand-business-email-hint"[^>]*>Required to finish setup\.<\/p>/);
  assert.match(review, /<dt>Selected workspace<\/dt><dd>\{brandName\}<\/dd>/);
  assert.match(review, /workEmailVerified \? "Verified" : "Not verified"/);
  assert.match(review, /draft\.work_email \? "Verify your work email to finish setup" : "Add a work email to continue"/);
  assert.match(review, /draft\.work_email \? "Send the link, then check again\." : "Edit your Business profile to add one\."/);
  assert.match(review, /disabled=\{!draft\.work_email \|\| requestingVerification \|\| checkingVerification\}/);
  assert.doesNotMatch(review, /Brand Desk is ready/);
  assert.match(review, /onRequestWorkEmailVerification\(\)/);
  assert.match(review, /onRefreshWorkEmailVerification\(\)/);
  assert.match(review, /disabled=\{!workEmailVerified \|\| finishing\}/);
  assert.match(review, /aria-describedby="brand-review-gate"/);
  assert.match(review, /aria-label="Edit business profile"/);
  assert.match(review, /aria-label="Edit campaign preferences"/);
});

test("Brand setup keeps versioned autosave and workspace selection handlers", () => {
  for (const file of [business, intent]) {
    assert.match(file, /useDraftAutosave\(draft, fields, onSave, onReload\)/);
    assert.match(file, /await autosave\.flush\(\)/);
    assert.match(file, /autosave\.applyChangesToLatestDraft\(\)/);
    assert.match(file, /Draft changed elsewhere/);
    assert.match(file, /Apply my changes/);
  }
  assert.match(business, /saved\.current_screen !== "BR-ONB-002"/);
  assert.match(intent, /saved\.current_screen !== "BR-ONB-003"/);
  assert.match(workspace, /onClick=\{\(\) => onChoose\(workspace\.workspaceId\)\}/);
});
