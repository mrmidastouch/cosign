import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { loadCampaignSnapshot } from "../src/lib/supabase/campaigns.ts";

const overview = await readFile(new URL("../src/components/brand/brand-campaign-overview.tsx", import.meta.url), "utf8");
const overviewRoute = await readFile(new URL("../src/app/brand/campaigns/[id]/page.tsx", import.meta.url), "utf8");
const navigation = await readFile(new URL("../src/components/brand/brand-campaign-navigation.tsx", import.meta.url), "utf8");
const applicantsRoute = await readFile(new URL("../src/app/brand/campaigns/[id]/applicants/page.tsx", import.meta.url), "utf8");

function fixture(publishedVersion) {
  const campaign = { kind: "ugc", latest_version: 5, published_version: publishedVersion,
    applications_close_at: "2026-11-29T00:00:00Z" };
  const queriedVersions = [];
  const client = { async rpc(name) {
    assert.equal(name, "get_campaign_version_financial_terms");
    return { data: [], error: null };
  }, from(table) {
    let version;
    const query = {
      select: () => query,
      eq(field, value) {
        if (field === "version") version = value;
        return query;
      },
      async order() { return { data: [], error: null }; },
      async maybeSingle() {
        if (table === "campaigns") return { data: campaign, error: null };
        if (table === "campaign_versions") {
          queriedVersions.push(version);
          return { data: { version, deliverable_items: [] }, error: null };
        }
        assert.equal(table, "campaign_ugc_details");
        return { data: null, error: null };
      },
    };
    return query;
  } };
  return { client, queriedVersions };
}

test("the overview shows the published brief while the editor can load unpublished changes", async () => {
  const { client, queriedVersions } = fixture(3);
  const published = await loadCampaignSnapshot(client, "campaign", "published_or_latest");
  const latest = await loadCampaignSnapshot(client, "campaign", "latest");
  assert.equal(published.version.version, 3);
  assert.equal(published.campaign.applications_close_at, "2026-11-29T00:00:00Z");
  assert.equal(latest.version.version, 5);
  assert.deepEqual(queriedVersions, [3, 5]);
  assert.match(overviewRoute, /loadCampaignSnapshot\(client, id, "published_or_latest"\)/);
  assert.match(overviewRoute, /applicationsOpen\(campaign\.application_intake, campaign\.applications_close_at, now\)/);
});

test("a campaign without a published brief can open its draft overview without exposing a published snapshot", async () => {
  const { client, queriedVersions } = fixture(null);
  const draft = await loadCampaignSnapshot(client, "campaign", "published_or_latest");
  assert.equal(draft.version.version, 5);
  assert.equal(await loadCampaignSnapshot(client, "campaign", "published"), null);
  assert.deepEqual(queriedVersions, [5]);
});

test("the Deliverables link tracks the current section and opens the entire checklist", () => {
  assert.match(navigation, /window\.addEventListener\("hashchange", update\)/);
  assert.match(navigation, /window\.addEventListener\("popstate", update\)/);
  assert.match(navigation, /const onDeliverables = onOverview && hash === "#deliverables"/);
  assert.match(navigation, /href="#deliverables" aria-current=\{onDeliverables \? "location" : undefined\}/);
  assert.match(navigation, /href=\{`\$\{overviewHref\}#deliverables`\}/);
  assert.match(overview, /id="deliverables" aria-labelledby="deliverables-title" tabIndex=\{-1\}/);
  assert.match(overview, /data\.deliverables\.map\(/);
  assert.doesNotMatch(applicantsRoute, /SiteHeader/);
});
