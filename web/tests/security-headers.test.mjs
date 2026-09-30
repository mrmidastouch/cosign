import assert from "node:assert/strict";
import test from "node:test";
import nextConfig from "../next.config.ts";

test("every website route receives baseline browser security headers", async () => {
  const rules = await nextConfig.headers();
  const rule = rules.find(({ source }) => source === "/:path*");
  assert.ok(rule, "the baseline rule must cover every route");

  const headers = Object.fromEntries(rule.headers.map(({ key, value }) => [key.toLowerCase(), value]));
  assert.equal(headers["x-content-type-options"], "nosniff");
  assert.equal(headers["x-frame-options"], "DENY");
  assert.equal(headers["referrer-policy"], "strict-origin-when-cross-origin");
});
