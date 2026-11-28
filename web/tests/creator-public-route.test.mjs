import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const page = await readFile(new URL("../src/app/creators/page.tsx", import.meta.url), "utf8");
const previews = await readFile(new URL("../src/components/public-site-previews.tsx", import.meta.url), "utf8");
const home = await readFile(new URL("../src/app/page.tsx", import.meta.url), "utf8");
const publicCampaigns = await readFile(new URL("../src/app/campaigns/page.tsx", import.meta.url), "utf8");
const publicCampaignDetail = await readFile(new URL("../src/app/campaigns/[id]/page.tsx", import.meta.url), "utf8");

test("Creator landing shows its own editorial image and labels the example brief", () => {
  assert.match(page, /<CreatorApplicationPreview \/>/);
  assert.match(previews, /src="\/images\/campaign-preview\/creator-ugc-hero\.webp"\s+alt="A creator filming a skincare routine on a phone\."/);
  assert.doesNotMatch(page, /CampaignWorkflowDiagram/);
  assert.match(page, /fallbackHref="\/campaigns" fallbackLabel="Browse campaigns" signupRole="creator"/);
  assert.match(page, /<span>Example brief<\/span>/);
  assert.match(page, /<Link href="\/campaigns">Browse campaigns/);
  assert.doesNotMatch(page, /Staging QA|Accepting applications/);
  assert.doesNotMatch(page, /Campaign formats|campaign-formats/);
  assert.doesNotMatch(`${page}\n${previews}`, /FOUR STAGES|guaranteed|demo|placeholder text/i);
});

test("the homepage opens a public published-campaign directory before account setup", () => {
  assert.match(home, /<PublicPrimaryAction fallbackHref="\/campaigns" fallbackLabel="Browse campaigns"/);
  assert.match(publicCampaigns, /createPublicMetadata\(\s*"Creator campaigns \| Cosign"/);
  assert.match(publicCampaigns, /<ConnectedCreatorBoard appearance="dark" browseOnly publicBrowse \/>/);
  assert.match(publicCampaignDetail, /<CampaignDetailPage \{\.\.\.props\} publicRoute \/>/);
  assert.match(publicCampaignDetail, /index: false, follow: false/);
});
