import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("Brand acceptance analytics is emitted only after the server confirms the decision", () => {
  const analytics = read("../src/lib/supabase/product-analytics.ts");
  const applicants = read("../src/components/brand/brand-applicants.tsx");
  const accept = applicants.match(/async function sendAccept\(retryPending: boolean\) \{([\s\S]*?)\n  \}/)?.[1];
  assert.ok(accept, "Brand accept handler exists");
  assert.match(analytics, /\| "campaign_application_accepted"/);
  assert.match(applicants, /const acceptedAnalyticsTracked = useRef\(new Set<string>\(\)\)/);
  assert.match(accept, /await session\.accept\(/);
  assert.match(accept, /await session\.retryPending\(\)/);
  assert.ok(accept.indexOf("productAnalytics?.track(\"campaign_application_accepted\")")
    > accept.indexOf("await session.accept("), "initial accept is confirmed before analytics is queued");
  assert.ok(accept.indexOf("productAnalytics?.track(\"campaign_application_accepted\")")
    > accept.indexOf("await session.retryPending()"), "uncertain accept is confirmed before analytics is queued");
  assert.match(accept, /if \(!acceptedAnalyticsTracked\.current\.has\(applicant\.application_id\)\)/);
  assert.match(accept, /acceptedAnalyticsTracked\.current\.add\(applicant\.application_id\)/);
});

test("both Brand applicant routes provide consent-aware analytics to acceptance actions", () => {
  for (const route of [
    "../src/app/brand/campaigns/[id]/applicants/page.tsx",
    "../src/app/brand/campaigns/[id]/applicants/[applicationId]/page.tsx",
  ]) {
    const page = read(route);
    assert.match(page, /import \{ ProductAnalyticsProvider \} from "@\/components\/analytics\/product-analytics-provider";/);
    assert.match(page, /<ProductAnalyticsProvider userId=\{data\.user\.id\} role="brand">[\s\S]*?<BrandApplicants[\s\S]*?<\/ProductAnalyticsProvider>/);
  }
});

test("acceptance analytics is restricted to the Brand applicants aggregate route", () => {
  const migration = read("../../supabase/migrations/20261023001000_product_analytics_application_acceptance.sql");
  const sqlTest = read("../../supabase/tests/product_analytics_application_acceptance.sql");
  assert.match(migration, /'campaign_application_accepted'/);
  assert.match(migration, /p_event_name = 'campaign_application_accepted'[\s\S]*?p_role <> 'brand' or p_route_key <> 'brand_applicants'/);
  assert.match(migration, /product_analytics_preferences preference[\s\S]*?return false;/);
  assert.doesNotMatch(migration, /application_id|creator_profile_id|campaign_id|deal_id|payload jsonb/i);
  assert.match(sqlTest, /Duplicate event ID was counted twice/);
  assert.match(sqlTest, /Creator route accepted a Brand acceptance event/);
  assert.match(sqlTest, /non-applicant route accepted a Brand acceptance event/);
});
