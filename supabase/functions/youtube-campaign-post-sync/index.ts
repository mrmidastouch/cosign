import { createYouTubeCampaignPostSyncHandler } from "../_shared/youtube-campaign-post-sync.mjs";

Deno.serve(createYouTubeCampaignPostSyncHandler({ env: Deno.env.toObject() }));
