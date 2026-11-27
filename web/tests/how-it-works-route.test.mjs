import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const page = await readFile(new URL(
  "../src/app/how-it-works/page.tsx", import.meta.url,
), "utf8");
const styles = await readFile(new URL(
  "../src/app/home.module.css", import.meta.url,
), "utf8");
const previews = await readFile(new URL(
  "../src/components/public-site-previews.tsx", import.meta.url,
), "utf8");

test("How It Works uses an accessible campaign journey and a clear public workflow", () => {
  assert.match(page, /id="how-title">How creator campaigns work<\/h1>/);
  assert.match(page, /CampaignProductJourneyPreview/);
  assert.match(previews, /aria-label="Campaign stages"/);
  assert.match(previews, /<ol>[\s\S]*?Brief[\s\S]*?Selection[\s\S]*?Terms[\s\S]*?Delivery[\s\S]*?<\/ol>/);
  assert.doesNotMatch(previews, /home-campaign-workspace-angled\.webp/);
  assert.doesNotMatch(previews, /product-tour\//);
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
