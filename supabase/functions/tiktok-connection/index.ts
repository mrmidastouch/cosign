import { createTikTokConnectionHandler } from "../_shared/tiktok-connection.mjs";

Deno.serve(createTikTokConnectionHandler({ env: Deno.env.toObject() }));
