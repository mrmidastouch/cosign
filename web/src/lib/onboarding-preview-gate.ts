import { getSupabaseConfig } from "./supabase/config";
import { getSiteOrigin } from "./site-origin";
import { brandBillingPreviewAllowed } from "./brand-billing-preview.mjs";

export function onboardingPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_ONBOARDING_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// The role-specific Desk routes are private product previews. They stay closed
// until the complete-account route, server reads, and empty/error states have
// been exercised with controlled Creator and Brand accounts.
export function creatorDeskPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_CREATOR_DESK_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// The full rank path remains a separate, default-off Creator preview until the
// owner-scoped rank-path RPC and its account states are verified together.
export function creatorRankPathPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_CREATOR_RANK_PATH_PREVIEW === "true"
    && creatorDeskPreviewReady();
}

export function brandDeskPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_BRAND_DESK_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Email signup needs a registered callback URL and confirmed mail template.
// Keep its route closed until that separate configuration has been checked.
export function emailSignInReady(): boolean {
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Social providers stay hidden from the active flow until their provider,
// project redirect allowlist, and website callback have been verified.
export function socialAuthPreviewReady(provider: "apple" | "google"): boolean {
  const flag = provider === "apple"
    ? "COSIGN_ENABLE_APPLE_AUTH_PREVIEW"
    : "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW";
  if (process.env[flag] !== "true") return false;
  try {
    getSupabaseConfig();
    getSiteOrigin();
    return true;
  } catch {
    return false;
  }
}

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

// Support tickets remain separately gated until their local migration is
// approved/applied and an MFA-enabled support operator is provisioned.
export function supportTicketsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW === "true"
    && emailAuthPreviewReady();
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

// Public Brand campaign cards depend on the handle-scoped anonymous RPC and
// the gated Creator campaign-detail route. Keep the profile section closed
// until the migration and a real published-campaign read have been checked.
export function publicBrandCampaignsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_PUBLIC_BRAND_CAMPAIGNS_PREVIEW === "true"
    && boardPreviewReady();
}

// Keep Brand campaign management separately gated until a real member account
// has exercised the hosted read path and the campaign/editor screens are ready.
export function brandCampaignPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Creator discovery is backed by migration thirty-six. Keep this Brand route
// closed until real-account access and visual parity are checked.
export function brandCreatorDiscoveryPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_BRAND_CREATORS_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Direct outreach composes over Creator discovery, campaign summaries, and the
// private Brand inbox. Keep its preview switch separate from those routes.
export function brandOutreachPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_BRAND_OUTREACH_PREVIEW === "true"
    && brandCreatorDiscoveryPreviewReady() && brandCampaignPreviewReady()
    && brandInboxPreviewReady();
}

// Exact Brand applicant links use a membership-checked single-record RPC.
export function brandApplicantDeepLinkPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_BRAND_APPLICANT_DEEPLINK_PREVIEW === "true"
    && brandCampaignPreviewReady();
}

// Creator Deals uses a role-scoped server read. Keep its route closed until
// that read is exercised with a real Creator account.
export function creatorDealsPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_CREATOR_DEALS_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// The exact-deal Creator workspace stays separately gated until live access
// and its detail route are verified.
export function creatorDealWorkspacePreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW === "true"
    && creatorDealsPreviewReady();
}

// Creator Community needs the private relationship migration, real-account
// authorization checks, and reviewed safety handling before the route opens.
export function creatorCommunityPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_CREATOR_COMMUNITY_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Circles require their own preview switch and explicit confirmation that the
// forward-only Circles migration passed its production verification gate.
export function creatorCirclesPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_CREATOR_CIRCLES_PREVIEW === "true"
    && process.env.COSIGN_CREATOR_CIRCLES_SCHEMA_READY === "true"
    && creatorCommunityPreviewReady();
}

// Private deal chat uses recipient-checked RPCs. Its switch stays separate
// from the Creator Deals reader until both routes are verified.
export function dealChatPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_DEAL_CHAT_PREVIEW === "true"
    && creatorDealsPreviewReady();
}

// Brand Inbox needs both the private-message and membership-scoped inbox RPCs.
export function brandInboxPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_BRAND_INBOX_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// The contract draft RPC is a local migration and the accepted-work flow still
// needs controlled-account verification. Require its own switch plus the
// already gated Brand campaign and inbox foundation.
export function brandContractsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW === "true"
    && brandCampaignPreviewReady() && brandInboxPreviewReady();
}

// Billing is a private Brand settings surface. Keep it closed until the Brand
// Desk can authenticate and resolve an owner-scoped workspace.
export function brandBillingPreviewReady(): boolean {
  return brandBillingPreviewAllowed(
    process.env.COSIGN_ENABLE_BRAND_BILLING_PREVIEW,
    brandDeskPreviewReady(),
  );
}

// Campaign rooms depend on Brand Inbox plus room-specific membership checks.
// Keep room entry separately gated until both surfaces are verified.
export function campaignRoomPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_CAMPAIGN_ROOM_PREVIEW === "true"
    && brandInboxPreviewReady();
}

// Creator room entry also needs the member-checked brief read. Keep it separate
// from Brand rooms and private deal chat until its route is verified.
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

// Push-preference settings need the notification preference migration in
// addition to the role's verified in-app notification destinations.
export function creatorNotificationPreferencesPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_NOTIFICATION_PREFERENCES_PREVIEW === "true"
    && creatorNotificationsPreviewReady();
}

export function brandNotificationPreferencesPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_NOTIFICATION_PREFERENCES_PREVIEW === "true"
    && brandNotificationsPreviewReady();
}
