import { createStripeLiveCreatorPayoutWebhookHandler } from "../_shared/stripe-live-creator-payout-webhook.mjs";

Deno.serve(createStripeLiveCreatorPayoutWebhookHandler({ env: Deno.env.toObject() }));
