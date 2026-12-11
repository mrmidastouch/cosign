import { createStripeLiveCreatorPayoutWorkerHandler } from "../_shared/stripe-live-creator-payout-worker.mjs";

Deno.serve(createStripeLiveCreatorPayoutWorkerHandler({ env: Deno.env.toObject() }));
