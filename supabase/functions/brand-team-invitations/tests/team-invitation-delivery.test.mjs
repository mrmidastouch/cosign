import assert from "node:assert/strict";
import test from "node:test";

import { sendBrandTeamInvitationEmail } from "../../_shared/work-email-delivery.mjs";

const base = {
  email: "teammate@example.test",
  token: "A".repeat(43),
  workspaceID: "a1000000-0000-4000-8000-000000000001",
  siteOrigin: "https://staging.example.test",
  provider: "brevo",
  apiKey: "brevo-test-key",
  from: "verify@example.test",
  senderName: "Cosign",
};

test("Brevo sends a seven-day invitation link with its token in the fragment", async () => {
  let captured;
  const delivered = await sendBrandTeamInvitationEmail({
    ...base,
    fetcher: async (url, options) => {
      captured = { url, options };
      return new Response(null, { status: 201 });
    },
  });

  assert.equal(delivered, true);
  assert.equal(captured.url, "https://api.brevo.com/v3/smtp/email");
  assert.equal(captured.options.headers["api-key"], "brevo-test-key");
  const body = JSON.parse(captured.options.body);
  assert.deepEqual(body.to, [{ email: base.email }]);
  assert.match(body.textContent, /expires in 7 days/);
  const link = new URL(body.textContent.match(/https:\/\/\S+/)?.[0] ?? "");
  assert.equal(link.origin, base.siteOrigin);
  assert.equal(link.pathname, "/app/brand/team");
  assert.equal(link.searchParams.get("workspace"), base.workspaceID);
  assert.equal(link.hash, `#token=${base.token}`);
  assert.equal(body.textContent.includes(`?workspace=${base.workspaceID}#token=`), true);
});

test("invalid invitation fields and provider failure do not claim delivery", async () => {
  let requests = 0;
  const fetcher = async () => {
    requests += 1;
    return new Response("blocked", { status: 403 });
  };

  assert.equal(await sendBrandTeamInvitationEmail({ ...base, workspaceID: "bad", fetcher }), false);
  assert.equal(await sendBrandTeamInvitationEmail({ ...base, email: "bad", fetcher }), false);
  assert.equal(await sendBrandTeamInvitationEmail({ ...base, token: "bad", fetcher }), false);
  assert.equal(await sendBrandTeamInvitationEmail({ ...base, from: "bad", fetcher }), false);
  assert.equal(requests, 0);

  assert.equal(await sendBrandTeamInvitationEmail({ ...base, fetcher }), false);
  assert.equal(requests, 1);
});
