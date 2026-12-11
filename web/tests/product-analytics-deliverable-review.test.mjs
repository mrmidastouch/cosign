import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("Brand deliverable outcomes are consent-gated, role and route allowlisted, and idempotent", () => {
  const migration = read("../../supabase/migrations/20261023001400_product_analytics_deliverable_review_outcomes.sql");
  const sql = read("../../supabase/tests/product_analytics_deliverable_review_outcomes.sql");
  for (const event of ["deliverable_approved", "deliverable_revision_requested"]) {
    assert.match(migration, new RegExp(`'${event}'`));
    assert.match(sql, new RegExp(`'${event}'`));
  }
  const eventFunction = migration.slice(migration.indexOf("create or replace function"));
  assert.match(eventFunction, /p_event_name in \('deliverable_approved', 'deliverable_revision_requested'\)[\s\S]*?p_role <> 'brand' or p_route_key <> 'brand_deal_messages'/);
  assert.match(eventFunction, /product_analytics_preferences preference[\s\S]*?return false;/);
  assert.doesNotMatch(eventFunction, /deal_id|deliverable_id|campaign_id|feedback|url|payload jsonb/i);
  assert.match(sql, /A retry counted the confirmed approval twice/);
  assert.match(sql, /Creator role accepted a Brand review outcome/);
  assert.match(sql, /A non-deal route accepted a Brand review outcome/);
  assert.match(sql, /Analytics was accepted after consent was revoked/);
});

test("web analytics follows only a confirmed review RPC or matching saved review history", () => {
  const panel = read("../src/components/deals/deal-deliverables-panel.tsx");
  const action = panel.match(/async function reviewAction\([\s\S]*?\n  \}\n\n  if \(scope === storageKey && accessDenied\)/)?.[0];
  assert.ok(action, "review handler exists");
  assert.match(action, /await runWithOwnerAccess\(client, userId, \(ownerClient\) =>/);
  assert.match(action, /return approveDealDeliverable\(ownerClient, attempt\);\s*\}\);[\s\S]*?confirmReview\(attempt\)/);
  assert.match(action, /return requestDealDeliverableRevision\(ownerClient[\s\S]*?confirmReview\(attempt\)/);
  assert.match(action, /hasDealDeliverableReview\(latest, attempt\)\) \{\s*confirmReview\(attempt\)/);
  assert.match(panel, /hasDealDeliverableReview\(items, pendingReview\)\) confirmReview\(pendingReview\)/);
  const confirm = panel.match(/const confirmReview = useCallback\([\s\S]*?\n  \},/)?.[0];
  assert.match(confirm, /track\("deliverable_approved", attempt\.requestId\)/);
  assert.match(confirm, /track\("deliverable_revision_requested", attempt\.requestId\)/);
  assert.match(panel, /hasDealDeliverableReview, hasDealDeliverableSubmission/);

  const provider = read("../src/components/analytics/product-analytics-provider.tsx");
  assert.match(provider, /idempotencyKey\?: string/);
  assert.match(provider, /analyticsEventIds\.current\.get\(operationKey\)/);
  assert.match(provider, /eventId, sessionId, role, eventName, routeKey/);
  assert.doesNotMatch(provider, /eventId: idempotencyKey|eventId: requestedEventId/);
});

test("saved review confirmation matches the exact decision state without exposing it to analytics", () => {
  const service = read("../src/lib/supabase/deal-deliverables.ts");
  const helper = service.match(/export function hasDealDeliverableReview\([\s\S]*?\n\}/)?.[0];
  assert.ok(helper, "saved-review confirmation helper exists");
  assert.match(helper, /review\.version === attempt\.expectedVersion/);
  assert.match(helper, /review\.by_me && review\.feedback === feedback/);
  assert.match(helper, /review\.request_id\?\.toLowerCase\(\) === attempt\.requestId\.toLowerCase\(\)/);
  assert.match(helper, /attempt\.action === "approve" \? "approved" : "revision_requested"/);
  assert.doesNotMatch(helper, /recordMyProductAnalyticsEvent|payload|eventId/);
});
