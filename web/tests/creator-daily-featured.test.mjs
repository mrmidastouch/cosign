import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const component = readFileSync(new URL("../src/components/desks/creator-daily-featured-preference.tsx", import.meta.url), "utf8");
const service = readFileSync(new URL("../src/lib/supabase/daily-featured-preference.ts", import.meta.url), "utf8");
const office = readFileSync(new URL("../src/components/desks/creator-office.tsx", import.meta.url), "utf8");
const types = readFileSync(new URL("../src/lib/supabase/database.types.ts", import.meta.url), "utf8");
const migration = readFileSync(new URL("../../supabase/migrations/20261028000100_daily_featured_creator_rotation.sql", import.meta.url), "utf8");

test("daily featured reads and writes use the authenticated route owner and validate RPC results", () => {
  assert.match(service, /runWithOwnerAccess\(client, expectedUserId, getMyDailyFeaturedPreference\)/);
  assert.match(service, /runWithOwnerAccess\(client, expectedUserId, \(ownerClient\) =>\s*setMyDailyFeaturedPreference\(ownerClient, optedIn\)\)/);
  assert.match(service, /client\.rpc\("get_my_daily_featured_preference"\)/);
  assert.match(service, /client\.rpc\("set_my_daily_featured_preference",\s*\{\s*p_opted_in: optedIn/);
  assert.match(service, /typeof data !== "boolean"/);
  assert.match(service, /data !== optedIn/);
  assert.match(types, /get_my_daily_featured_preference:\s*\{\s*Args: never\s*Returns: boolean/);
  assert.match(types, /set_my_daily_featured_preference:\s*\{\s*Args: \{ p_opted_in: boolean \}\s*Returns: boolean/);
  assert.match(migration, /where preference\.owner_user_id = auth\.uid\(\)/);
  assert.match(migration, /where account\.user_id = v_owner/);
});

test("Creator Office exposes reversible daily discovery opt-in with loading, save, error, and retry states", () => {
  assert.match(office, /<CreatorDailyFeaturedPreference userId=\{userId\}\/?>/);
  assert.match(component, /Daily featured rotation/);
  assert.match(component, /Published profiles rotate evenly; popularity doesn’t affect placement/);
  assert.match(component, /You can change your choice at any time/);
  assert.match(component, /Loading your preference…/);
  assert.match(component, /Saving your choice…/);
  assert.match(component, /role="alert"/);
  assert.match(component, /onClick=\{retry\}>Try again/);
  assert.match(component, /role="switch"[\s\S]*?aria-checked=\{optedIn\}[\s\S]*?save\(!optedIn\)/);
  assert.match(component, /optedIn \? "Opted in" : "Opted out"/);
  assert.match(component, /operation\.current !== operationId/);
  assert.match(component, /Read the preference/);
});
