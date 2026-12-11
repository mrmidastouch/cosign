import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const diagram = await readFile(new URL(
  "../src/components/campaign-workflow-diagram.tsx", import.meta.url,
), "utf8");

test("campaign workflow exposes every step as visible semantic text", () => {
  for (const summary of [
    "choose whether the Creator applies or the Brand invites them",
    "Review the campaign, choose whether the Creator applies or the Brand invites them, confirm the terms, and submit the work for review.",
    "Choose your Creator profile and connected account.",
  ]) {
    assert.ok(diagram.includes(summary), `missing text equivalent: ${summary}`);
  }
  assert.match(diagram, /aria-labelledby=\{`\$\{mode\}-workflow-title`\}/);
  assert.match(diagram, /aria-describedby=\{`\$\{mode\}-workflow-summary`\}/);
  assert.match(diagram, /<ol className=\{styles\.stageList\} aria-label="Campaign stages">/);
  assert.match(diagram, /<h3 className=\{styles\.stageTitle\}>\{stage\.title\}<\/h3>/);
  assert.match(diagram, /<p className=\{styles\.stageDescription\}>\{stage\.description\}<\/p>/);
  assert.doesNotMatch(diagram, /<picture|next\/image|aria-hidden="true"[^>]*className=\{styles\.stageTitle\}/);
});

test("workflow stage numbering is decorative while the ordered list conveys sequence", () => {
  assert.match(diagram, /<ol className=\{styles\.stageList\} aria-label="Campaign stages">/);
  assert.match(diagram, /<span className=\{styles\.stageIndex\} aria-hidden="true">/);
  assert.match(diagram, /String\(index \+ 1\)\.padStart\(2, "0"\)/);
});

test("selection routes remain explicit without becoming the only semantic content", () => {
  assert.match(diagram, /branches: \["Creator applies", "Brand invites"\]/);
  assert.match(diagram, /branches: \["Review applications", "Invite a Creator"\]/);
  assert.match(diagram, /summary: "Set the campaign scope, choose a Creator through an application or direct invitation, confirm the terms, and review the submitted work\./);
  assert.match(diagram, /className=\{styles\.routeBranches\} aria-label="Selection routes"/);
});
