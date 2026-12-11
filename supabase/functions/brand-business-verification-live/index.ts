import { createPersonaBusinessVerificationStartHandler } from "../_shared/persona-business-verification.mjs";

Deno.serve(createPersonaBusinessVerificationStartHandler({ env: Deno.env.toObject(), mode: "production" }));
