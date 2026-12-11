import { createSupportAttachmentCleanupHandler } from "../_shared/support-attachment-cleanup.mjs";

Deno.serve(createSupportAttachmentCleanupHandler({ env: Deno.env.toObject() }));
