import { getSupabaseConfig } from "./supabase/config";
import { getSiteOrigin } from "./site-origin";
import { brandBillingPreviewAllowed } from "./brand-billing-preview.mjs";
import { authEmailDeliveryReady, authFlowAvailable, isAuthPreviewEnvironment } from "./auth-availability.mjs";
import { accountLifecyclePreviewAllowed } from "./account-lifecycle-preview.mjs";
import { brandWorkEmailVerificationEnvironmentAllowed, brandWorkEmailVerificationTargetAllowed } from "./supabase/brand-work-email-verification";
import { tiktokConnectionPreviewAllowed } from "./tiktok-web-connection.mjs";
import { instagramConnectionPreviewAllowed } from "./instagram-web-connection.mjs";
import { creatorWalletWithdrawalPreviewAllowed } from "./creator-wallet-withdrawal-preview";

export function onboardingPreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_ONBOARDING_PREVIEW !== "true") return false;
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Work-email challenges are an explicit non-production preview. The public
// flag controls the client action, while this server check keeps the token
// landing page from reading a production session when the preview is closed.
export function brandWorkEmailVerificationPreviewReady(): boolean {
  if (process.env.NEXT_PUBLIC_COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW !== "true"
      || !brandWorkEmailVerificationEnvironmentAllowed(process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV)) return false;
  try {
    const config = getSupabaseConfig();
    if (!brandWorkEmailVerificationTargetAllowed(
      process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
      config.url,
    )) return false;
    getSiteOrigin();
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

export function partnerWorkspaceReady(): boolean {
  return process.env.COSIGN_ENABLE_PARTNER_WORKSPACE === "true";
}

export function creatorWalletWithdrawalPreviewReady(): boolean {
  if (!creatorDeskPreviewReady()) return false;
  try {
    return creatorWalletWithdrawalPreviewAllowed(
      process.env.COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW,
      process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
      getSiteOrigin(),
      getSupabaseConfig().url,
    );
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

// Web TikTok Login Kit is available only in an explicit local/Staging preview
// against Cosign's exact non-production Supabase project. Provider credentials,
// callback configuration, and the Edge Function still fail closed server-side.
export function tiktokConnectionPreviewReady(): boolean {
  try {
    const config = getSupabaseConfig();
    return tiktokConnectionPreviewAllowed({
      enabled: process.env.COSIGN_ENABLE_TIKTOK_CONNECTION_PREVIEW,
      backendEnvironment: process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
      siteOrigin: getSiteOrigin(),
      supabaseURL: config.url,
    });
  } catch {
    return false;
  }
}

// Instagram Business Login uses a short-lived, owner-bound server attempt.
// The web preview is restricted to the exact non-production Supabase project.
export function instagramConnectionPreviewReady(): boolean {
  try {
    const config = getSupabaseConfig();
    return instagramConnectionPreviewAllowed({
      enabled: process.env.COSIGN_ENABLE_INSTAGRAM_CONNECTION_PREVIEW,
      backendEnvironment: process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
      siteOrigin: getSiteOrigin(),
      supabaseURL: config.url,
    });
  } catch {
    return false;
  }
}

// Existing accounts can sign in when the public Supabase client is configured.
export function emailSignInReady(): boolean {
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

export function dealReviewsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_DEAL_REVIEWS_PREVIEW === "true"
    && authPreviewEnvironmentReady() && emailSignInReady();
}

export function creatorPerformanceAvailability() {
  let youtube = false;
  try {
    const origin = getSiteOrigin();
    youtube = process.env.COSIGN_YOUTUBE_ENABLED === "true" && origin.startsWith("https://")
      && (process.env.COSIGN_YOUTUBE_ALLOWED_WEB_ORIGINS ?? "").split(",").some((value) => value.trim() === origin);
  } catch { /* Without a configured origin, provider actions stay closed. */ }
  return {
    tiktok: tiktokConnectionPreviewReady() && process.env.COSIGN_TIKTOK_VIDEO_LIST_ENABLED === "true",
    youtube,
    instagram: instagramConnectionPreviewReady(),
  };
}

export function dealCompletionDisputesPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW === "true"
    && authPreviewEnvironmentReady() && emailSignInReady();
}

export function contentReportsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_CONTENT_REPORTS_PREVIEW === "true"
    && authPreviewEnvironmentReady() && emailSignInReady();
}

// Social providers stay hidden from the active flow until their provider,
// project redirect allowlist, and website callback have been verified.
export function socialAuthPreviewReady(provider: "apple" | "google"): boolean {
  const flag = provider === "apple"
    ? "COSIGN_ENABLE_APPLE_AUTH_PREVIEW"
    : "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW";
  return authFlowAvailable(
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
    {
      previewEnabled: process.env[flag] === "true",
      callbackConfigurationReady: authCallbackConfigurationReady(),
    },
  );
}

function authPreviewEnvironmentReady(): boolean {
  return isAuthPreviewEnvironment(process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV ?? "");
}

function productionAuthCallbackReady(flag: string): boolean {
  return authFlowAvailable(
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
    {
      productionEnabled: process.env[flag] === "true",
      callbackConfigurationReady: authCallbackConfigurationReady(),
    },
  );
}

function authCallbackConfigurationReady(): boolean {
  try {
    getSupabaseConfig();
    getSiteOrigin();
    return true;
  } catch {
    return false;
  }
}

function authEmailDeliveryConfigured(): boolean {
  return authEmailDeliveryReady(
    process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
    process.env.COSIGN_AUTH_EMAIL_DELIVERY_VERIFIED === "true",
  );
}

// Production auth flows use explicit launch flags. Preview flags never open
// production signup, recovery, or social-provider callbacks.
export function emailSignupReady(): boolean {
  const productionReady = productionAuthCallbackReady("COSIGN_ENABLE_EMAIL_SIGNUP")
    && authEmailDeliveryConfigured()
    && onboardingPreviewReady();
  return productionReady || (
    authPreviewEnvironmentReady()
    && authEmailDeliveryConfigured()
    && emailAuthPreviewReady()
  );
}

export function passwordRecoveryReady(): boolean {
  return (productionAuthCallbackReady("COSIGN_ENABLE_EMAIL_RECOVERY")
      && authEmailDeliveryConfigured())
    || (authPreviewEnvironmentReady()
      && authEmailDeliveryConfigured()
      && passwordRecoveryPreviewReady());
}

export function socialAuthReady(provider: "apple" | "google"): boolean {
  const flag = provider === "apple" ? "COSIGN_ENABLE_APPLE_AUTH" : "COSIGN_ENABLE_GOOGLE_AUTH";
  // Existing provider-linked accounts can authenticate independently of the
  // onboarding preview. Supabase's signup setting remains the separate gate
  // for creating new accounts.
  const productionReady = productionAuthCallbackReady(flag);
  return productionReady || socialAuthPreviewReady(provider);
}

// Email callbacks also serve password recovery. Keep callback readiness
// separate from signup so existing users can reset passwords while new account
// creation remains closed.
export function emailAuthCallbackPreviewReady(): boolean {
  return authCallbackConfigurationReady();
}

export function emailAuthPreviewReady(): boolean {
  if (!authPreviewEnvironmentReady()
      || process.env.COSIGN_ENABLE_EMAIL_AUTH_PREVIEW !== "true"
      || !onboardingPreviewReady()) return false;
  return emailAuthCallbackPreviewReady();
}

// Recovery additionally needs the reset-email redirect URL in Supabase Auth.
export function passwordRecoveryPreviewReady(): boolean {
  return authPreviewEnvironmentReady()
    && process.env.COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW === "true"
    && emailAuthCallbackPreviewReady();
}

// The preference table is hosted, but the settings surface still needs an
// authenticated account and an end-to-end UI check before release routing.
export function appearanceSettingsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_APPEARANCE_SETTINGS_PREVIEW === "true"
    && onboardingPreviewReady();
}

// Account export and deletion use owner-authorized database RPCs. Keep the
// controls closed unless the explicit Staging/local flag, backend, and trusted
// origin are configured; production remains unavailable through this preview.
export function accountLifecyclePreviewReady(): boolean {
  if (process.env.COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW !== "true") return false;
  try {
    const config = getSupabaseConfig();
    return accountLifecyclePreviewAllowed({
      enabled: process.env.COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW,
      backendEnvironment: process.env.NEXT_PUBLIC_COSIGN_BACKEND_ENV,
      siteOrigin: getSiteOrigin(),
      supabaseURL: config.url,
    });
  } catch {
    return false;
  }
}

export function brandOwnershipTransferPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_BRAND_OWNERSHIP_TRANSFER_PREVIEW === "true"
    && accountLifecyclePreviewReady();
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
// public campaign detail, not the separate signed-in Creator Board preview.
export function publicBrandCampaignsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_PUBLIC_BRAND_CAMPAIGNS_PREVIEW === "true"
    && emailSignInReady();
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

export function brandCampaignReportsPreviewReady(): boolean {
  return process.env.COSIGN_ENABLE_BRAND_CAMPAIGN_REPORTS_PREVIEW === "true"
    && brandCampaignPreviewReady();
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

// Creator Deals uses a role-scoped server read and is now available to
// authenticated, completed Creator accounts.
export function creatorDealsPreviewReady(): boolean {
  try {
    getSupabaseConfig();
    return true;
  } catch {
    return false;
  }
}

// Deal details use the same authenticated Creator route and server access
// checks as My deals.
export function creatorDealWorkspacePreviewReady(): boolean {
  return creatorDealsPreviewReady();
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
