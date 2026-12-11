import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const component = read("../src/components/community/creator-circles.tsx");
const analytics = read("../src/lib/supabase/product-analytics.ts");
const migration = read("../../supabase/migrations/20261023000500_creator_circle_message_analytics.sql");

test("confirmed Creator Circle messages emit the consent-gated aggregate event", () => {
  const send = component.match(/async function sendMessage\(event: FormEvent<HTMLFormElement>\) \{([\s\S]*?)\n  \}/)?.[1];
  assert.ok(send, "Circle message submit handler exists");
  assert.match(send, /productAnalytics\?\.track\("creator_circle_message_sent"\)/);
  assert.ok(send.indexOf("updateEcho(result.messageId") < send.indexOf("track(\"creator_circle_message_sent\")"),
    "analytics is recorded only in the server-confirmed action callback");
  assert.match(analytics, /\| "creator_circle_message_sent"/);
  assert.match(migration, /'creator_circle_message_sent'[\s\S]*?'deliverable_submitted'/);
  assert.match(migration, /p_role = 'creator' and left\(p_route_key, 8\) <> 'creator_'/);
  assert.match(migration, /if not exists \([\s\S]*?product_analytics_preferences preference[\s\S]*?return false;/);
  assert.doesNotMatch(migration, /message_body|circle_id|channel_id|payload jsonb/i);
});
