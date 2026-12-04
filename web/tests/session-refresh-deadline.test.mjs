import test from "node:test";
import assert from "node:assert/strict";
import { runSessionRefresh } from "../src/lib/supabase/session-refresh-deadline.ts";
import { sessionUnavailableHtml } from "../src/lib/supabase/session-unavailable.ts";

test("a completed refresh can write cookies before its response is returned", async () => {
  let writes = 0;
  const success = await runSessionRefresh(async (isCurrent) => {
    if (isCurrent()) writes++;
  }, 100);
  assert.equal(success, true);
  assert.equal(writes, 1);
});

test("a timed-out refresh cannot write cookies after the fallback response", async () => {
  let release;
  let writes = 0;
  const pending = new Promise((resolve) => { release = resolve; });
  const result = await runSessionRefresh(async (isCurrent) => {
    await pending;
    if (isCurrent()) writes++;
  }, 10);
  assert.equal(result, false);
  release();
  await pending;
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(writes, 0);
});

test("a rejected refresh returns a failure without a late cookie write", async () => {
  let isCurrent;
  const result = await runSessionRefresh(async (check) => {
    isCurrent = check;
    throw new Error("offline");
  }, 100);
  assert.equal(result, false);
  assert.equal(isCurrent(), false);
});

test("the retry reloads the current URL without embedding request data in HTML", () => {
  assert.match(sessionUnavailableHtml(), /<a href="">Try again<\/a>/);
});
