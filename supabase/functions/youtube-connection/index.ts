import { createYouTubeConnectionHandler } from "../_shared/youtube-connection.mjs";

Deno.serve(createYouTubeConnectionHandler({ env: Deno.env.toObject() }));
