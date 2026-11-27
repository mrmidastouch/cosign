import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const creatorPage = await readFile(new URL("../src/app/creators/page.tsx", import.meta.url), "utf8");
const brandPage = await readFile(new URL("../src/app/brands/page.tsx", import.meta.url), "utf8");

test("public Creator and Brand pages use direct copy and keep their working routes", () => {
  assert.match(creatorPage, /Find creator campaigns/);
  assert.match(creatorPage, /Browse briefs, apply, and track accepted work through delivery\./);
  assert.match(brandPage, /Manage creator campaigns/);
  assert.match(brandPage, /Publish briefs, choose creators, and review submitted work\./);
  assert.match(creatorPage, /Review a campaign brief/);
  assert.match(brandPage, /From brief to review/);
  assert.match(creatorPage, /alt="An unbranded skincare tube on a warm neutral set\."/);
  assert.doesNotMatch(creatorPage, /featuredCampaignSummary|One short-form video concept and a caption\./);
  assert.doesNotMatch(creatorPage, /Campaign formats|campaign-formats|Illustrative photo|not campaign media/);
  assert.doesNotMatch(brandPage, /Campaign formats|campaign-formats/);
  assert.match(creatorPage, /<CreatorApplicationPreview \/>/);
  assert.match(brandPage, /<BrandCampaignPreview \/>/);

  for (const [page, fallbackHref, fallbackLabel] of [
    [creatorPage, "/campaigns", "Browse campaigns"],
    [brandPage, "/how-it-works", "See how it works"],
  ]) {
    assert.ok(page.includes(`fallbackHref="${fallbackHref}" fallbackLabel="${fallbackLabel}"`));
  }
});
