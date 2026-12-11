import { createStripeTestPaymentIntentHandler } from "../_shared/stripe-test-payment-intent.mjs";

Deno.serve(createStripeTestPaymentIntentHandler({ env: Deno.env.toObject() }));
