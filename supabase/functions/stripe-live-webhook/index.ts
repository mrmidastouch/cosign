import { createStripeLiveWebhookHandler } from "../_shared/stripe-live-webhook.mjs";

Deno.serve(createStripeLiveWebhookHandler({ env: Deno.env.toObject() }));
