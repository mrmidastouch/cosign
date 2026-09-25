import assert from "node:assert/strict";
import test from "node:test";
import { getSiteOrigin } from "../src/lib/site-origin.ts";

test("Auth callbacks accept only a configured, trusted site origin", () => {
  const keys = ["COSIGN_SITE_ORIGIN", "NEXT_PUBLIC_COSIGN_BACKEND_ENV"];
  const original = Object.fromEntries(keys.map((key) => [key, process.env[key]]));
  try {
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "production";

    delete process.env.COSIGN_SITE_ORIGIN;
    assert.throws(getSiteOrigin, /missing/);
    process.env.COSIGN_SITE_ORIGIN = "https://cosign.example/path";
    assert.throws(getSiteOrigin, /trusted HTTPS origin/);
    process.env.COSIGN_SITE_ORIGIN = "https://cosign.example?next=outside";
    assert.throws(getSiteOrigin, /trusted HTTPS origin/);
    process.env.COSIGN_SITE_ORIGIN = "https://user:pass@cosign.example";
    assert.throws(getSiteOrigin, /trusted HTTPS origin/);
    process.env.COSIGN_SITE_ORIGIN = "http://cosign.example";
    assert.throws(getSiteOrigin, /trusted HTTPS origin/);
    process.env.COSIGN_SITE_ORIGIN = "http://localhost:3000";
    assert.throws(getSiteOrigin, /trusted HTTPS origin/);

    process.env.COSIGN_SITE_ORIGIN = "https://cosign.example/";
    assert.equal(getSiteOrigin(), "https://cosign.example");

    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV = "development";
    process.env.COSIGN_SITE_ORIGIN = "http://localhost:3000";
    assert.equal(getSiteOrigin(), "http://localhost:3000");
  } finally {
    for (const key of keys) {
      if (original[key] === undefined) delete process.env[key];
      else process.env[key] = original[key];
    }
  }
});
