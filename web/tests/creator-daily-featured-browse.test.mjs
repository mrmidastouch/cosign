import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const component = readFileSync(new URL("../src/components/desks/creator-daily-featured-creators.tsx", import.meta.url), "utf8");
const office = readFileSync(new URL("../src/components/desks/creator-office.tsx", import.meta.url), "utf8");
const service = readFileSync(new URL("../src/lib/supabase/daily-featured-creators.ts", import.meta.url), "utf8");
const styles = readFileSync(new URL("../src/components/desks/creator-office.module.css", import.meta.url), "utf8");

test("CR-028 Creator Office browses the authenticated server-selected profiles", () => {
  assert.match(office, /<CreatorDailyFeaturedCreators userId=\{userId\}\/?>/);
  assert.match(component, /loadDailyFeaturedCreatorsForOwner\(client, userId\)/);
  assert.match(component, /key=\{userId\}/);
  assert.match(component, /href=\{`\/profiles\/\$\{encodeURIComponent\(creator\.handle\)\}`\}/);
  assert.match(component, /creator\.displayName/);
  assert.match(component, /creator\.niches\[0\] \|\| creator\.experience \|\| creator\.campaignTypes\[0\] \|\| creator\.bio\?\.trim\(\)/);
  assert.match(component, /Today’s featured profiles couldn’t load/);
  assert.match(component, /No Creator profiles are featured today/);
  assert.match(component, /Try again/);
  assert.match(service, /client\.rpc\("list_daily_featured_creators"\)/);
  assert.match(service, /runWithOwnerAccess\(client, expectedUserId, listDailyFeaturedCreators\)/);
  assert.match(service, /data\.length > 3/);
  assert.doesNotMatch(component, /follower|engagement|views|sample profile|mock profile/i);
});

test("CR-028 layout is a compact responsive list with keyboard-visible links", () => {
  assert.match(styles, /\.dailyFeaturedList\s*\{[^}]*display:\s*grid/);
  assert.match(styles, /\.dailyFeaturedLink\s*\{[^}]*min-height:\s*44px/);
  assert.match(styles, /\.dailyFeaturedLink:focus-visible/);
  assert.match(styles, /@media \(max-width:\s*520px\)[\s\S]*?\.dailyFeaturedList > li/);
});

test("CR-028 refreshes a stale UTC-day selection when the Office returns to focus", () => {
  assert.match(component, /new Date\(\)\.toISOString\(\)\.slice\(0, 10\)/);
  assert.match(component, /document\.addEventListener\("visibilitychange", refreshForUtcDayChange\)/);
  assert.match(component, /window\.addEventListener\("focus", refreshForUtcDayChange\)/);
  assert.match(component, /loadedUtcDay\.current !== today && inFlightUtcDay\.current !== today/);
  assert.match(component, /refreshForUtcDayChange\(\);\s*\}, \[refreshForUtcDayChange, state\]\)/);
  assert.doesNotMatch(component, /setInterval\(/);
});
