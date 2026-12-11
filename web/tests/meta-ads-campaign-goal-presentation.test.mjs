import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const read = (path) => readFile(new URL(path, import.meta.url), "utf8");

const [editor, detail, applicants, room, workspace, deals] = await Promise.all([
  read("../src/components/brand/brand-campaign-editor.tsx"),
  read("../src/components/campaigns/campaign-detail-page.tsx"),
  read("../src/components/brand/brand-applicants.tsx"),
  read("../src/components/campaign-room.tsx"),
  read("../src/components/deals/creator-deal-workspace.tsx"),
  read("../src/components/deals/creator-deals.tsx"),
]);

test("Meta Ads campaign goal is required in the outline and shown before publishing", () => {
  assert.match(editor, /label: "Campaign goal", complete: Boolean\(form\.requirements\.trim\(\)\),\s*target: "campaign-campaign-goal"/);
  assert.match(editor, /snapshot\.kind === "meta_ads" && area\("requirements", "Campaign goal"[\s\S]*?"campaign-campaign-goal"\)/);
  assert.match(editor, /snapshot\.kind !== "meta_ads" && area\("requirements", "Other requirements"\)/);
  assert.match(editor, /snapshot\.kind === "meta_ads" && form\.requirements\.trim\(\)[\s\S]*?<strong>Campaign goal:<\/strong> \{form\.requirements\.trim\(\)\}/);
});

test("Meta Ads goal is named consistently in the Creator and Brand campaign views", () => {
  assert.match(detail, /detail\.campaign_type === "meta_ads"\s*\? "Campaign goal" : "Requirements"/);
  assert.match(applicants, /brief\.kind === "meta_ads" \? "Campaign goal" : "Requirements"/);
  assert.match(room, /context\.campaignType === "meta_ads" \? "Campaign goal" : "Requirements"/);
  assert.match(workspace, /workspace\.campaign_type === "meta_ads" \? "Campaign goal" : "Requirements"/);
  assert.match(deals, /workspace\.campaign_type === "meta_ads" \? "Campaign goal" : "Requirements"/);
});
