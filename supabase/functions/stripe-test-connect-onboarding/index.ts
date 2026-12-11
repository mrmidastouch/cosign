import { createStripeTestConnectOnboardingHandler } from "../_shared/stripe-test-connect-onboarding.mjs";

Deno.serve(createStripeTestConnectOnboardingHandler({ env: Deno.env.toObject() }));
