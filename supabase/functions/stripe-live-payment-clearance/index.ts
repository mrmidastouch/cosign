import { createStripeLivePaymentClearanceHandler } from "../_shared/stripe-live-payment-clearance.mjs";

Deno.serve(createStripeLivePaymentClearanceHandler({ env: Deno.env.toObject() }));
