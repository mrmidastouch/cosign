import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const deals = readFileSync(new URL("../src/components/deals/creator-deals.tsx", import.meta.url), "utf8");

test("Creator Deals refreshes from its verified owner's notifications and when the page returns", () => {
  assert.match(deals, /import \{ subscribeToMyNotificationChanges \} from "@\/lib\/supabase\/in-app-notifications"/);
  assert.match(deals, /if \(authMatchesOwner !== true\) return;[\s\S]*?subscribeToMyNotificationChanges\(\s*client, normalizedUserId, scheduleRefresh, scheduleRefresh,/);
  assert.match(deals, /sessionOwnerId\.current === normalizedUserId/);
  assert.match(deals, /window\.addEventListener\("focus", scheduleRefresh\)/);
  assert.match(deals, /window\.addEventListener\("pageshow", scheduleRefresh\)/);
  assert.match(deals, /document\.addEventListener\("visibilitychange", onVisibilityChange\)/);
  assert.match(deals, /if \(!active \|\| sessionOwnerId\.current !== normalizedUserId[\s\S]*?document\.visibilityState !== "visible" \|\| scheduledRefresh !== null\) return/);
  assert.match(deals, /setRetry\(\(current\) => current \+ 1\)/);
  assert.match(deals, /unsubscribe\(\);[\s\S]*?window\.removeEventListener\("focus", scheduleRefresh\);[\s\S]*?document\.removeEventListener\("visibilitychange", onVisibilityChange\)/);
});
