import { createYouTubePerformanceHandler } from "../_shared/youtube-performance.mjs";

Deno.serve(createYouTubePerformanceHandler({ env: Deno.env.toObject() }));
