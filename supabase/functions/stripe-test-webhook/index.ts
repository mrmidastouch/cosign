import { createStripeTestWebhookHandler } from "../_shared/stripe-test-webhook.mjs";

Deno.serve(createStripeTestWebhookHandler({ env: Deno.env.toObject() }));
