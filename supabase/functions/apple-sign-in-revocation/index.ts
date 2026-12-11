import { createAppleRevocationCaptureHandler } from "../_shared/apple-sign-in-revocation.mjs";

Deno.serve(createAppleRevocationCaptureHandler({ env: (name: string) => Deno.env.get(name) }));
