import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const page = await readFile(new URL(
  "../src/app/how-it-works/page.tsx", import.meta.url,
), "utf8");
const styles = await readFile(new URL(
  "../src/app/home.module.css", import.meta.url,
), "utf8");
const preview = await readFile(new URL(
  "../src/components/home-workspace-preview.tsx", import.meta.url,
), "utf8");

test("How It Works uses a described campaign workspace and a clear public workflow", () => {
  assert.match(page, /id="how-title">How creator campaigns work<\/h1>/);
  assert.match(page, /<HomeWorkspacePreview \/>/);
  assert.match(preview, /campaign-workspace-presentation-v3\.png/);
  assert.match(preview, /alt="An angled presentation of a Cosign skincare campaign workspace/);
  assert.match(page, /styles\.heroInner/);
  assert.match(page, /styles\.campaignStages/);
  assert.doesNotMatch(page, /CampaignStepRail|CampaignWorkflowDiagram|<svg/);
  assert.match(page, /fallbackHref="\/campaigns" fallbackLabel="Browse campaigns"/);
  assert.match(page, /href="\/creators"/);
  assert.match(page, /href="\/brands"/);
});

test("workflow rows state the process without duplicate labels or summary copy", () => {
  for (const phrase of ["Review the campaign", "Apply or accept an invitation", "Agree on the terms", "Submit work for review"]) {
    assert.ok(page.includes(phrase), `workflow includes ${phrase}`);
  }
  assert.match(styles, /\.stageList\s*\{/);
  assert.match(styles, /\.campaignStages\s*\{/);
  assert.doesNotMatch(page, /className="eyebrow"|participants:|stageParticipants/);
  assert.doesNotMatch(page, /The same campaign moves from its published brief/);
  assert.doesNotMatch(page, /\bguaranteed\b|\blegal contract\b|\bdemo\b/i);
});
