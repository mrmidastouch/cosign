import { createCreatorPerformanceHandler } from "../_shared/creator-performance.mjs";

Deno.serve(createCreatorPerformanceHandler({ env: Deno.env.toObject() }));
