import { createPersonaBusinessVerificationWebhookHandler } from "../_shared/persona-business-verification.mjs";

Deno.serve(createPersonaBusinessVerificationWebhookHandler({ env: Deno.env.toObject(), mode: "production" }));
