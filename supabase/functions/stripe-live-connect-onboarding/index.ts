import { createStripeLiveConnectOnboardingHandler } from "../_shared/stripe-live-connect-onboarding.mjs";

Deno.serve(createStripeLiveConnectOnboardingHandler({ env: Deno.env.toObject() }));
