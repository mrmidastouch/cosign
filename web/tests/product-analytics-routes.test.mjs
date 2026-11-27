import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");

test("authenticated account pages use distinct role-safe aggregate routes", () => {
  const analytics = read("../src/lib/supabase/product-analytics.ts");
  assert.match(analytics, /if \(pathname === "\/app\/creator\/profile\/edit"\) return "creator_profile_settings";/);
  assert.match(analytics, /if \(pathname === "\/app\/creator\/profile\/accounts"\) return "creator_social_accounts";/);
  assert.match(analytics, /if \(pathname === "\/app\/brand\/profile\/edit"\) return "brand_profile_settings";/);
  assert.match(analytics, /if \(pathname === "\/app\/brand\/billing"\) return "brand_billing";/);
  const routeMapper = analytics.slice(analytics.indexOf("export function productAnalyticsRouteKey"));
  const creatorRoutes = routeMapper.slice(routeMapper.indexOf('if (role === "creator")'), routeMapper.indexOf('if (pathname === "/brand/campaigns")'));
  const brandRoutes = routeMapper.slice(routeMapper.indexOf('if (pathname === "/brand/campaigns")'));
  assert.match(creatorRoutes, /if \(pathname === "\/app\/creator\/profile\/edit"\) return "creator_profile_settings";/);
  assert.match(creatorRoutes, /if \(pathname === "\/app\/creator\/profile\/accounts"\) return "creator_social_accounts";/);
  assert.doesNotMatch(creatorRoutes, /brand_profile_settings|brand_billing/);
  assert.match(brandRoutes, /if \(pathname === "\/app\/brand\/billing"\) return "brand_billing";/);
  assert.match(brandRoutes, /if \(pathname === "\/app\/brand\/profile\/edit"\) return "brand_profile_settings";/);
  assert.doesNotMatch(analytics, /pathname\.startsWith\("\/app\/brand\/profile\/"\)\s*\|\|\s*pathname\.startsWith\("\/app\/brand\/billing"\)/);
});

test("database route checks and function accept only the added bounded categories", () => {
  const migration = read("../../supabase/migrations/20261023000800_product_analytics_account_routes.sql");
  const sqlTest = read("../../supabase/tests/product_analytics_account_routes.sql");
  for (const route of [
    "creator_profile_settings", "creator_social_accounts", "brand_profile_settings", "brand_billing",
  ]) {
    assert.match(migration, new RegExp(`'${route}'`));
    assert.match(sqlTest, new RegExp(`'${route}'`));
  }
  assert.match(migration, /p_role = 'creator' and left\(p_route_key, 8\) <> 'creator_'/);
  assert.match(migration, /p_role = 'brand' and left\(p_route_key, 6\) <> 'brand_'/);
  assert.match(migration, /product_analytics_preferences preference[\s\S]*?return false;/);
  assert.doesNotMatch(migration, /profile_id|workspace_id|account_id|email|handle|payload jsonb/i);
});
