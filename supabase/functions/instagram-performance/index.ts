import { createInstagramPerformanceHandler } from "../_shared/instagram-performance.mjs";

Deno.serve(createInstagramPerformanceHandler({ env: Deno.env.toObject() }));
