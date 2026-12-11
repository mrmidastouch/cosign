import { createStripeTestCreatorWithdrawalHandler } from "../_shared/stripe-test-creator-withdrawal.mjs";

Deno.serve(createStripeTestCreatorWithdrawalHandler({ env: Deno.env.toObject() }));
