import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";
import { GET } from "../src/app/auth/tiktok/callback/route.ts";

test("native TikTok browser fallback is non-caching and removes callback parameters", async () => {
  const response = GET();
  const html = await response.text();
  assert.equal(response.status, 200);
  assert.match(response.headers.get("content-type"), /^text\/html/);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.equal(response.headers.get("referrer-policy"), "no-referrer");
  assert.match(html, /Return to the Cosign app and try connecting TikTok again/);
  const script = html.match(/<script>([^<]+)<\/script>/)?.[1];
  assert.equal(script, 'history.replaceState(null,"",location.pathname);');
  assert.ok(response.headers.get("content-security-policy").includes(`'sha256-${createHash("sha256").update(script).digest("base64")}'`));
});
