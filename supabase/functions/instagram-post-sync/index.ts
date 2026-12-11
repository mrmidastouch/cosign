import { createInstagramPostSyncHandler } from "../_shared/instagram-post-sync.mjs";

Deno.serve(createInstagramPostSyncHandler({ env: Deno.env.toObject() }));
