import { getSupabaseConfig } from "./supabase/config";
import { getSiteOrigin } from "./site-origin";

export function onboardingPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_ONBOARDING_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Email signup needs a registered callback URL and confirmed mail template.
// Keep its route closed until that separate configuration has been checked.
export function emailAuthPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_EMAIL_AUTH_PREVIEW !== "true"
      || !onboardingPreviewReady()) return false;
  try {
    getSiteOrigin();
    return true;
  } catch {
    return false;
  }
}

// Recovery additionally needs the reset-email redirect URL in Supabase Auth.
export function passwordRecoveryPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW === "true"
    && emailAuthPreviewReady();
}

// The preference table is hosted, but the settings surface still needs an
// authenticated account and an end-to-end UI check before release routing.
export function appearanceSettingsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_APPEARANCE_SETTINGS_PREVIEW === "true"
    && onboardingPreviewReady();
}

// The Board RPC is prepared locally but not deployed. Keep the route closed
// until that migration and a real published campaign have been verified.
export function boardPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_BOARD_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Brand summaries depend on a newer local-only RPC. Keep this route separate
// from onboarding and Creator Board preview controls until it is hosted.
export function brandCampaignPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Creator discovery uses local-only migration thirty-six. Keep this Brand
// route closed until its scoped read is hosted and tested with real accounts.
export function brandCreatorDiscoveryPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_BRAND_CREATORS_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Direct outreach requires local-only discovery, campaign summaries, and the
// private Brand inbox. One default-off switch cannot expose missing routes.
export function brandOutreachPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_BRAND_OUTREACH_PREVIEW === "true"
    && brandCreatorDiscoveryPreviewReady() && brandCampaignPreviewReady()
    && brandInboxPreviewReady();
}

// Exact Brand applicant links use a later local-only single-record RPC.
export function brandApplicantDeepLinkPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_BRAND_APPLICANT_DEEPLINK_PREVIEW === "true"
    && brandCampaignPreviewReady();
}

// Creator Deals depends on local-only migration twenty-six. Its route stays
// closed until that read is hosted and exercised with a real Creator account.
export function creatorDealsPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_CREATOR_DEALS_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// The exact-deal Creator workspace uses local-only migration thirty-nine.
export function creatorDealWorkspacePreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW === "true"
    && creatorDealsPreviewReady();
}

// Private deal chat uses local-only migration twenty-seven. The separate
// switch prevents a deployed Creator Deals reader from exposing a missing RPC.
export function dealChatPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_DEAL_CHAT_PREVIEW === "true"
    && creatorDealsPreviewReady();
}

// Brand Inbox needs both local-only private message and Inbox read RPCs.
export function brandInboxPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_BRAND_INBOX_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Campaign rooms require local-only migration twenty-nine in addition to
// Brand Inbox. Keep the room link and route closed until both are hosted.
export function campaignRoomPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_CAMPAIGN_ROOM_PREVIEW === "true"
    && brandInboxPreviewReady();
}

// Creator room entry also needs the member-checked brief read in local-only
// migration thirty. It is separate from Brand room and private deal chat.
export function creatorRoomPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_CREATOR_ROOM_PREVIEW === "true"
    && creatorDealsPreviewReady();
}

// The in-app feed targets both private and campaign room routes. Keep each
// role's feed closed until every route it can expose has been hosted.
export function creatorNotificationsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_NOTIFICATIONS_PREVIEW === "true"
    && dealChatPreviewReady() && creatorRoomPreviewReady();
}

export function brandNotificationsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_NOTIFICATIONS_PREVIEW === "true"
    && brandInboxPreviewReady() && campaignRoomPreviewReady()
    && brandApplicantDeepLinkPreviewReady();
}
