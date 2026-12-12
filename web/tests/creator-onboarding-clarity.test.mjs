import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const source = (name) => readFileSync(new URL(`../src/components/onboarding/${name}.tsx`, import.meta.url), "utf8");
const accounts = source("creator-accounts-step");
const experience = source("creator-experience-step");
const niches = source("creator-niches-step");
const work = source("creator-work-step");
const review = source("creator-review-step");
const workStyles = readFileSync(new URL("../src/components/onboarding/creator-work-step.module.css", import.meta.url), "utf8");
const steps = [accounts, experience, niches, work, review].join("\n");

test("Creator setup uses concise, specific headings and selection guidance", () => {
  assert.match(accounts, /<h1 id="creator-accounts-title">Your profile<\/h1>/);
  assert.match(experience, /<h1 id="creator-experience-title">Your experience<\/h1>/);
  assert.match(niches, /<h1 id="creator-niches-title">Niches and creative style<\/h1>/);
  assert.match(niches, /<legend>Creative style<\/legend>/);
  assert.match(niches, /\{fields\.niches\.length\} selected · 1–5/);
  assert.match(niches, /\{fields\.creative_signature\.length\} selected · 3–5/);
  assert.doesNotMatch(niches, /creator-choices__progress/);
  assert.doesNotMatch(steps, /One shared workspace|Creators and brands work together here|Your next small win/i);
});

test("Creator accounts display verified records and retain real upload and autosave flows", () => {
  assert.match(accounts, /connections\.filter\(\(connection\) => platform\.keys\.includes\(connection\.platform\)\)/);
  assert.match(accounts, /connectionStatus\(account\)/);
  assert.match(accounts, /Account linking is currently unavailable/);
  assert.match(accounts, /createProfileMediaUploadPlan\(draft\.profile_id, "creator", file\)/);
  assert.match(accounts, /await onUploadPhoto\(pending\.plan, pending\.file\)/);
  assert.match(accounts, /useDraftAutosave\(draft, fields, onSave, onReload\)/);
  assert.match(accounts, /await autosave\.flush\(\)/);
  for (const file of [accounts, experience, niches, work]) {
    assert.match(file, /useDraftAutosave\(draft, fields, onSave, onReload\)/);
    assert.match(file, /autosave\.applyChangesToLatestDraft\(\)/);
    assert.match(file, /Draft changed elsewhere/);
    assert.match(file, /Apply my changes/);
  }
});

test("Creator work examples keep the required range, URL validation, and compact save feedback", () => {
  assert.match(work, /Add 3–6 shareable links to published work\./);
  assert.match(work, /3 required · up to 3 optional\. Replace example\.com links\./);
  assert.match(work, /<ol className=\{styles\.list\}/);
  assert.match(work, /Work example \{index \+ 1\}/);
  assert.match(work, /index >= 3 && <small>Optional<\/small>/);
  assert.match(work, /Array\.from\(\{ length: 6 \}/);
  assert.match(work, /type="url"/);
  assert.doesNotMatch(work, /creator-work__card|creator-work__grid/);
  assert.match(workStyles, /grid-template-columns: 30px minmax\(0, 1fr\)/);
  assert.match(workStyles, /@media \(max-width: 480px\)/);
  assert.match(work, /validateCreatorStep\(fieldsRef\.current, "CON-ONB-004"\)/);
  assert.match(work, /work_example_urls: draft\.work_example_urls/);
  assert.match(work, /fields\.work_example_urls\.filter\(isUsableCreatorWorkExampleURL\)/);
  assert.match(work, /clearedPlaceholderIndexes\.push\(position\)/);
  assert.match(work, /nextIssues\[`work_example_urls\.\$\{clearedIndex\}`\] = ""/);
  assert.match(work, /value=\{isPlaceholderCreatorWorkExampleURL\(fields\.work_example_urls\[index\] \?\? ""\) \? "" : fields\.work_example_urls\[index\] \?\? ""\}/);
  assert.match(work, /placeholder=\{isPlaceholderCreatorWorkExampleURL\(fields\.work_example_urls\[index\] \?\? ""\) \? "Add a real work link"/);
  assert.match(work, /aria-describedby=\{issues\[`work_example_urls\.\$\{index\}`\] \? `creator-work-guidance creator-work-error-\$\{index\}` : "creator-work-guidance"\}/);
  assert.match(work, /onChange=\{\(event\) => updateExample\(index, event\.target\.value\)\}/);
  assert.match(work, /onBlur=\{\(\) => \{ void autosave\.flush\(\)\.catch\(\(\) => \{\}\); \}\}/);
  assert.match(work, /current_screen: "CON-ONB-005"/);
  assert.match(work, /autosave\.status === "saved" \? "Saved"/);
  assert.match(work, /autosave\.status === "error" \? "Couldn’t save"/);
});

test("Creator review preserves edit actions and allows finishing with deferred social linking", () => {
  assert.match(review, /<h1 id="creator-review-title">Review profile<\/h1>/);
  assert.match(review, /aria-label="Edit niches and creative style"/);
  assert.match(review, /connection\.ownership_verified_at !== null/);
  assert.match(review, /disabled=\{finishing\}/);
  assert.doesNotMatch(review, /disabled=\{!hasVerifiedAccount \|\| finishing\}/);
  assert.match(review, /Profile → Social accounts before applying to campaigns or withdrawing/);
  assert.match(review, /onEditAccounts/);
  assert.match(review, /onEditExperience/);
  assert.match(review, /onEditNiches/);
  assert.match(review, /onEditWork/);
  assert.match(review, /onSaveProgress/);
  assert.match(review, /aria-describedby="creator-review-gate"/);
  assert.match(review, /Finish setup to complete your profile\./);
  assert.doesNotMatch(review, /Finish setup to open Creator Desk/);
});
