import assert from "node:assert/strict";
import { test } from "node:test";
import { stripStripePaymentReturnParameters } from "../src/lib/supabase/stripe-payment-return-url.mjs";

test("removes Stripe redirect credentials and preserves app routing state", () => {
  const result = stripStripePaymentReturnParameters(
    "https://join-cosign.com/app/brand/deals/deal-1?workspace=workspace-1&payment_intent=pi_test123&payment_intent_client_secret=pi_test123_secret_sensitive&redirect_status=succeeded#payment",
  );
  const cleaned = new URL(result.cleanURL);

  assert.equal(result.hadStripeReturn, true);
  assert.equal(cleaned.pathname, "/app/brand/deals/deal-1");
  assert.equal(cleaned.searchParams.get("workspace"), "workspace-1");
  assert.equal(cleaned.hash, "#payment");
  assert.equal(cleaned.searchParams.has("payment_intent"), false);
  assert.equal(cleaned.searchParams.has("payment_intent_client_secret"), false);
  assert.equal(cleaned.searchParams.has("redirect_status"), false);
  assert.equal(result.cleanURL.includes("sensitive"), false);
});

test("leaves a URL unchanged when there is no Stripe redirect result", () => {
  const url = "https://join-cosign.com/app/brand/deals/deal-1?workspace=workspace-1#payment";
  assert.deepEqual(stripStripePaymentReturnParameters(url), {
    hadStripeReturn: false,
    cleanURL: url,
  });
});
