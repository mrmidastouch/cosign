import { createStripeLivePaymentIntentHandler } from "../_shared/stripe-payment-intent.mjs";

Deno.serve(createStripeLivePaymentIntentHandler({ env: Deno.env.toObject() }));
