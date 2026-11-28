import assert from "node:assert/strict";
import test from "node:test";
import { GET } from "../src/app/.well-known/apple-app-site-association/route.ts";

test("Apple association serves the signed app and its public link routes as JSON", async () => {
  const response = GET();
  assert.equal(response.status, 200);
  assert.match(response.headers.get("content-type"), /^application\/json\b/);
  assert.equal(response.headers.get("location"), null);
  const { applinks } = await response.json();
  const app = applinks.details.find((entry) => entry.appIDs.includes("DFJXDBVT57.com.join-cosign.ios"));
  assert.ok(app);
  for (const path of ["/profiles/*", "/campaigns/????????-????-????-????-????????????", "/support", "/app/support"]) {
    assert.ok(app.components.some((component) => component["/"] === path), `${path} must be associated`);
  }
  const ticket = "????????-????-????-????-????????????";
  assert.ok(app.components.some((component) => component["/"] === "/app/support" && component["?"] === `ticket=${ticket}`));
  assert.ok(app.components.some((component) => component["/"] === "/app/support"
    && component["?"]?.mode === "contact" && component["?"]?.ticket === ticket));
  assert.ok(app.components.some((component) => component["/"] === "/auth/tiktok/callback"));
  assert.ok(app.components.some((component) => component["/"] === "/auth"
    && component["?"]?.mode === "signup" && component["?"]?.ref === "*"));
});
