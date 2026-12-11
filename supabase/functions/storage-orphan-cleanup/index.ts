import { createOrphanMediaCleanupHandler } from "../_shared/orphan-media-cleanup.mjs";

Deno.serve(createOrphanMediaCleanupHandler({ env: Deno.env.toObject() }));
