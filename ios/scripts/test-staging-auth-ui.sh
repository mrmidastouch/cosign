#!/bin/sh
set -eu
set -o pipefail

# Run signed-out/Staging sign-in UI checks with credentials read only from
# web/.env.development.local, or the single ignored second-Creator QA fixture.
# Credentials are placed in a mode-0600 temporary file; only that file's path
# is added to a private per-run test scheme.

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
ENV_FILE="$REPO_ROOT/web/.env.development.local"
CONFIG_DIR="$REPO_ROOT/ios/Cosign/Config"
GENERATED_CONFIG="$CONFIG_DIR/Supabase.staging.local.xcconfig"
CONFIG_LOCK="$GENERATED_CONFIG.lock"
SCHEME="$REPO_ROOT/ios/Cosign.xcodeproj/xcshareddata/xcschemes/Cosign QA.xcscheme"
USER_SCHEME_DIR="$REPO_ROOT/ios/Cosign.xcodeproj/xcuserdata/$(id -un).xcuserdatad/xcschemes"
TEMP_SCHEME_NAME="Cosign Staging Auth QA-$$-$(date +%s)"
TEMP_SCHEME="$USER_SCHEME_DIR/$TEMP_SCHEME_NAME.xcscheme"
EXPECTED_PROJECT_REF="uezrfdruqotvwzlzglqi"
EXPECTED_SUPABASE_URL="https://$EXPECTED_PROJECT_REF.supabase.co"
BUNDLE_ID="com.join-cosign.ios"
QA_ACCOUNT="${COSIGN_STAGING_QA_ACCOUNT:-default}"
PROFILE_ONLY="${COSIGN_STAGING_QA_PROFILE_ONLY:-NO}"
EXPECT_BRAND_DEAL_MESSAGE="${COSIGN_STAGING_QA_EXPECT_BRAND_DEAL_MESSAGE:-NO}"
ANALYTICS_RESTORE_TO="${COSIGN_STAGING_QA_ANALYTICS_RESTORE_TO:-}"
STRIPE_CONNECT_PREVIEW="NO"
SUPPORT_TICKETS_PREVIEW="NO"
YOUTUBE_CONNECTION_PREVIEW="NO"
INSTAGRAM_CONNECTION_PREVIEW="NO"
AUTH_TEST_CLASS="NativeOnboardingFlowUITests"
TEST_WITHOUT_BUILDING="${COSIGN_STAGING_QA_TEST_WITHOUT_BUILDING:-NO}"
FRIEND_DELIVERY="${COSIGN_STAGING_QA_FRIEND_DELIVERY:-NO}"
KEEP_SIMULATOR="${COSIGN_STAGING_QA_KEEP_SIMULATOR:-NO}"
CONTENT_SIZE="${COSIGN_STAGING_QA_CONTENT_SIZE:-}"
DEAL_PAYMENT_RECORDS="${COSIGN_STAGING_QA_ENABLE_DEAL_PAYMENT_RECORDS:-NO}"
PUBLIC_CONTENT_REPORTS="${COSIGN_STAGING_QA_PUBLIC_CONTENT_REPORTS:-NO}"
PUBLIC_CAMPAIGN_REPORT_SUBMIT="${COSIGN_STAGING_QA_PUBLIC_CAMPAIGN_REPORT_SUBMIT:-NO}"
EXPORT_FILES_DESTINATION="${COSIGN_STAGING_QA_EXPORT_FILES_DESTINATION:-NO}"
DELETION_DEAL_HOLD="${COSIGN_STAGING_QA_DELETION_DEAL_HOLD:-NO}"

case "$DELETION_DEAL_HOLD" in
    NO) ;;
    YES)
        if [ "$QA_ACCOUNT" != creator-deletion-hold-routes ] || [ "$PROFILE_ONLY" != YES ] \
            || [ "$DEAL_PAYMENT_RECORDS" != NO ] || [ "$KEEP_SIMULATOR" != NO ]; then
            printf '%s\n' 'Deal hold acceptance requires the isolated synthetic Creator deletion-hold run with payment records off.' >&2
            exit 1
        fi
        unset XCODE_XCCONFIG_FILE COSIGN_QA_EMAIL COSIGN_QA_PASSWORD
        ;;
    *) printf '%s\n' 'COSIGN_STAGING_QA_DELETION_DEAL_HOLD must be YES or NO.' >&2; exit 1 ;;
esac

case "$EXPORT_FILES_DESTINATION" in
    NO) ;;
    YES)
        if [ "$QA_ACCOUNT" != brand-account-data ] || [ "$PROFILE_ONLY" != YES ] \
            || [ "$TEST_WITHOUT_BUILDING" != NO ] || [ "$KEEP_SIMULATOR" != NO ] \
            || [ "${COSIGN_STAGING_QA_KEEP_EVIDENCE:-NO}" != NO ]; then
            printf '%s\n' 'Files destination acceptance requires a fresh-build Brand Account & data run with private cleanup.' >&2
            exit 1
        fi
        unset XCODE_XCCONFIG_FILE COSIGN_QA_EMAIL COSIGN_QA_PASSWORD
        ;;
    *) printf '%s\n' 'COSIGN_STAGING_QA_EXPORT_FILES_DESTINATION must be YES or NO.' >&2; exit 1 ;;
esac

case "$QA_ACCOUNT" in
    brand-universal-links)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_QA_PASSWORD"
        AUTH_TEST="testStagingCampaignAndSupportLinksOpenForBrandRequester"
        SUPPORT_TICKETS_PREVIEW="YES"
        ;;
    creator-universal-links)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingSupportLinkHidesAnotherRequestersCase"
        SUPPORT_TICKETS_PREVIEW="YES"
        ;;
    brand-account-data)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_QA_PASSWORD"
        AUTH_TEST="testStagingBrandCanPrepareAccountExportAndReadDeletionHoldWithoutSendingEmail"
        ;;
    brand-deletion-reconciliation)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_QA_PASSWORD"
        AUTH_TEST="testStagingBrandReconcilesReversibleDeletionFromSecondSession"
        ;;
    default)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_QA_PASSWORD"
        AUTH_TEST="testConfirmedStagingBrandAccountSignInResumesProfileReview"
        ;;
    creator)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorAccountSignInOpensCreatorDesk"
        ;;
    creator-desk-card-standard)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorDeskCardStandardSizeVisualCheck"
        ;;
    creator-desk-card-accessibility)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorDeskCardAccessibilitySizeVisualCheck"
        ;;
    creator-community-navigation)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorDeskToSocialRootTabSwitch"
        ;;
    creator-profile-save)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorProfileEditCanSaveAndRestoreCreativeSignature"
        ;;
    creator-public-profile)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorCanPreviewPublishedProfileWithoutEditing"
        ;;
    creator-referral)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorReferralPendingRoute"
        ;;
    creator-board)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorBoardCampaignDetailOpensAndCloses"
        ;;
    creator-apply-public-ugc)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorCanSubmitPublicUGCWorkflowApplication"
        ;;
    creator-reopen-public-ugc)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorReopensAcceptedPublicUGCApplication"
        ;;
    creator-accepted-outreach)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorOpensAcceptedOutreachWorkroom"
        ;;
    creator-notifications)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorNotificationFeedLoadsWithoutMarkingRead"
        ;;
    creator-notification-detail)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorReadPrivateMessageNoticeOpensConversationWithoutChangingUnreadCount"
        ;;
    creator-deal-notification)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorNotificationOpensExactBrandDealMessage"
        ;;
    creator-notification-save)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorNotificationCategoryPreferenceCanSaveAndRestore"
        ;;
    creator-analytics-preference)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorAnalyticsPreferenceCanSaveAndRestore"
        ;;
    creator-analytics-preference-read)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorAnalyticsPreferenceCanBeReadWithoutSaving"
        ;;
    creator-analytics-event)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorAnalyticsPageViewCanBeCollectedWithConsent"
        ;;
    creator-analytics-restore)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorAnalyticsConsentCanBeRestoredAfterEventAcceptance"
        ;;
    creator-deal-compose)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorDealConversationShowsDraftSendsAndReloadsMessage"
        ;;
    creator-deal-realtime)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testCreatorConversationForegroundRealtimeRemainsLiveWithoutSending"
        AUTH_TEST_CLASS="DealForegroundRealtimeStagingUITests"
        ;;
    creator-support-ticket)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorCanCreateAndReadInAppSupportCase"
        SUPPORT_TICKETS_PREVIEW="YES"
        ;;
    creator-tour)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorAccountSignInOpensCreatorDesk"
        ;;
    creator-signin-diagnostic)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorAccountSignInOpensCreatorDesk"
        ;;
    creator-recovery-entry)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testSignedOutLaunchLeadsToEmailEntryWithoutProductDemo"
        ;;
    signup-confirmation-resume)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_QA_PASSWORD"
        AUTH_TEST="testStagingPendingEmailConfirmationCanResumeWithoutSending"
        ;;
    creator-wallet)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorWalletRouteOpensFromOffice"
        ;;
    creator-stripe-connect)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorCanStartStripeTestConnectOnboarding"
        STRIPE_CONNECT_PREVIEW="YES"
        ;;
    creator-youtube)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorSignInLeavesCreatorDeskReadyForOAuth"
        YOUTUBE_CONNECTION_PREVIEW="YES"
        ;;
    creator-calendar)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorCampaignCalendarRouteOpensFromOffice"
        ;;
    creator-performance)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorPerformanceWaitsForTikTokSetup"
        ;;
    creator-setup)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_PASSWORD"
        AUTH_TEST="testStagingEmailSignInResumesCreatorSetupWhenCredentialsProvided"
        SUPPORT_TICKETS_PREVIEW="YES"
        ;;
    account-switch)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_PASSWORD"
        AUTH_TEST="testStagingAccountSwitchFromCreatorToBrandDoesNotLeakWorkspaceState"
        ;;
    creator-export)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorCanPrepareAccountExport"
        ;;
    creator-deletion)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorCanRequestAndCancelAccountDeletion"
        ;;
    creator-deletion-hold-routes)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorCanReviewAccountDeletionHoldRoutes"
        if [ "$DELETION_DEAL_HOLD" != YES ]; then SUPPORT_TICKETS_PREVIEW="YES"; fi
        ;;
    creator-clear-deletion)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorWithClearPreflightCanConfirmAndCancelAccountDeletion"
        ;;
    creator-clear-deletion-recovery)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorRecoversCancellationAfterAppRelaunch"
        ;;
    creator-friend-delivery)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        QA_CREDENTIALS_SOURCE="$REPO_ROOT/.qa-local/cosign-realtime-qa.json"
        AUTH_TEST="testStagingCreatorFriendDeliveryUsesSyntheticPairAndAuthenticatedHistory"
        ;;
    creator-realtime-recipient)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_REALTIME_RECIPIENT_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_REALTIME_RECIPIENT_QA_PASSWORD"
        QA_CREDENTIALS_SOURCE="$REPO_ROOT/.qa-local/cosign-realtime-qa.json"
        AUTH_TEST="testStagingRealtimeRecipientCanChooseCreatorRole"
        ;;
    creator-realtime-setup)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_REALTIME_RECIPIENT_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_REALTIME_RECIPIENT_QA_PASSWORD"
        QA_CREDENTIALS_SOURCE="$REPO_ROOT/.qa-local/cosign-realtime-qa.json"
        AUTH_TEST="testStagingRealtimeRecipientCanSaveInitialCreatorProfileStep"
        INSTAGRAM_CONNECTION_PREVIEW="YES"
        ;;
    creator-daily-featured)
        QA_EMAIL_VARIABLE="COSIGN_STAGING_CREATOR_QA_EMAIL"
        QA_PASSWORD_VARIABLE="COSIGN_STAGING_CREATOR_QA_PASSWORD"
        AUTH_TEST="testStagingCreatorDailyFeatureOptInShowsProfileAndRestoresPreference"
        ;;
    *)
        printf '%s\n' 'COSIGN_STAGING_QA_ACCOUNT must be brand-account-data, brand-deletion-reconciliation, brand-universal-links, default, creator, creator-universal-links, creator-community-navigation, creator-desk-card-standard, creator-desk-card-accessibility, creator-profile-save, creator-public-profile, creator-referral, creator-board, creator-apply-public-ugc, creator-accepted-outreach, creator-notifications, creator-notification-detail, creator-deal-notification, creator-notification-save, creator-analytics-preference, creator-analytics-preference-read, creator-analytics-event, creator-analytics-restore, creator-deal-compose, creator-deal-realtime, creator-support-ticket, creator-tour, creator-signin-diagnostic, creator-recovery-entry, signup-confirmation-resume, creator-wallet, creator-stripe-connect, creator-youtube, creator-calendar, creator-performance, creator-setup, account-switch, creator-export, creator-deletion, creator-deletion-hold-routes, creator-clear-deletion, creator-clear-deletion-recovery, creator-realtime-recipient, creator-realtime-setup, creator-friend-delivery, or creator-daily-featured.' >&2
        exit 1
        ;;
esac

case "$ANALYTICS_RESTORE_TO" in
    ""|true|false) ;;
    *)
        printf '%s\n' 'COSIGN_STAGING_QA_ANALYTICS_RESTORE_TO must be true or false.' >&2
        exit 1
        ;;
esac
if [ "$QA_ACCOUNT" = creator-analytics-restore ] && [ -z "$ANALYTICS_RESTORE_TO" ]; then
    printf '%s\n' 'creator-analytics-restore requires COSIGN_STAGING_QA_ANALYTICS_RESTORE_TO=true or false.' >&2
    exit 1
fi
if [ "$QA_ACCOUNT" != creator-analytics-restore ] && [ -n "$ANALYTICS_RESTORE_TO" ]; then
    printf '%s\n' 'COSIGN_STAGING_QA_ANALYTICS_RESTORE_TO is only valid with creator-analytics-restore.' >&2
    exit 1
fi

if [ "$PROFILE_ONLY" = YES ]; then
    if [ "$QA_ACCOUNT" != brand-account-data ] \
        && [ "$QA_ACCOUNT" != brand-universal-links ] && [ "$QA_ACCOUNT" != creator-universal-links ] \
        && [ "$QA_ACCOUNT" != brand-deletion-reconciliation ] \
        && [ "$QA_ACCOUNT" != creator ] && [ "$QA_ACCOUNT" != creator-profile-save ] \
        && [ "$QA_ACCOUNT" != creator-public-profile ] \
        && [ "$QA_ACCOUNT" != creator-setup ] \
        && [ "$QA_ACCOUNT" != creator-referral ] \
        && [ "$QA_ACCOUNT" != creator-board ] \
        && [ "$QA_ACCOUNT" != creator-community-navigation ] \
        && [ "$QA_ACCOUNT" != creator-desk-card-standard ] \
        && [ "$QA_ACCOUNT" != creator-desk-card-accessibility ] \
        && [ "$QA_ACCOUNT" != creator-apply-public-ugc ] \
        && [ "$QA_ACCOUNT" != creator-reopen-public-ugc ] \
        && [ "$QA_ACCOUNT" != creator-accepted-outreach ] \
        && [ "$QA_ACCOUNT" != creator-notifications ] \
        && [ "$QA_ACCOUNT" != creator-notification-detail ] \
        && [ "$QA_ACCOUNT" != creator-deal-notification ] \
        && [ "$QA_ACCOUNT" != creator-notification-save ] \
        && [ "$QA_ACCOUNT" != creator-analytics-preference ] \
        && [ "$QA_ACCOUNT" != creator-analytics-preference-read ] \
        && [ "$QA_ACCOUNT" != creator-analytics-event ] \
        && [ "$QA_ACCOUNT" != creator-analytics-restore ] \
        && [ "$QA_ACCOUNT" != creator-tour ] \
        && [ "$QA_ACCOUNT" != creator-wallet ] \
        && [ "$QA_ACCOUNT" != creator-stripe-connect ] \
        && [ "$QA_ACCOUNT" != creator-youtube ] \
        && [ "$QA_ACCOUNT" != creator-calendar ] \
        && [ "$QA_ACCOUNT" != creator-performance ] \
        && [ "$QA_ACCOUNT" != creator-signin-diagnostic ] \
        && [ "$QA_ACCOUNT" != creator-recovery-entry ] \
        && [ "$QA_ACCOUNT" != signup-confirmation-resume ] \
        && [ "$QA_ACCOUNT" != creator-deal-compose ] \
        && [ "$QA_ACCOUNT" != creator-deal-realtime ] \
        && [ "$QA_ACCOUNT" != account-switch ] \
        && [ "$QA_ACCOUNT" != creator-export ] \
        && [ "$QA_ACCOUNT" != creator-deletion ] \
        && [ "$QA_ACCOUNT" != creator-deletion-hold-routes ] \
        && [ "$QA_ACCOUNT" != creator-clear-deletion ] \
        && [ "$QA_ACCOUNT" != creator-clear-deletion-recovery ] \
        && [ "$QA_ACCOUNT" != creator-support-ticket ] \
        && [ "$QA_ACCOUNT" != creator-friend-delivery ] \
        && [ "$QA_ACCOUNT" != creator-realtime-recipient ] \
        && [ "$QA_ACCOUNT" != creator-realtime-setup ] \
        && [ "$QA_ACCOUNT" != creator-daily-featured ]; then
        printf '%s\n' 'COSIGN_STAGING_QA_PROFILE_ONLY=YES requires a focused Staging QA account.' >&2
        exit 1
    fi
    if [ "$QA_ACCOUNT" = creator ]; then
        AUTH_TEST="testStagingCreatorProfileEditorVisualCheck"
    fi
    if [ "$QA_ACCOUNT" = creator-desk-card-standard ]; then
        AUTH_TEST="testStagingCreatorDeskCardStandardSizeVisualCheck"
    fi
    if [ "$QA_ACCOUNT" = creator-desk-card-accessibility ]; then
        AUTH_TEST="testStagingCreatorDeskCardAccessibilitySizeVisualCheck"
    fi
    if [ "$QA_ACCOUNT" = creator-public-profile ]; then
        AUTH_TEST="testStagingCreatorCanPreviewPublishedProfileWithoutEditing"
    fi
elif [ "$PROFILE_ONLY" != NO ]; then
    printf '%s\n' 'COSIGN_STAGING_QA_PROFILE_ONLY must be YES or NO.' >&2
    exit 1
fi

case "$EXPECT_BRAND_DEAL_MESSAGE" in
    YES|NO) ;;
    *)
        printf '%s\n' 'COSIGN_STAGING_QA_EXPECT_BRAND_DEAL_MESSAGE must be YES or NO.' >&2
        exit 1
        ;;
esac
case "$TEST_WITHOUT_BUILDING" in
    YES|NO) ;;
    *)
        printf '%s\n' 'COSIGN_STAGING_QA_TEST_WITHOUT_BUILDING must be YES or NO.' >&2
        exit 1
        ;;
esac
case "$FRIEND_DELIVERY" in
    YES|NO) ;;
    *)
        printf '%s\n' 'COSIGN_STAGING_QA_FRIEND_DELIVERY must be YES or NO.' >&2
        exit 1
        ;;
esac
case "$KEEP_SIMULATOR" in
    YES|NO) ;;
    *)
        printf '%s\n' 'COSIGN_STAGING_QA_KEEP_SIMULATOR must be YES or NO.' >&2
        exit 1
        ;;
esac
case "$CONTENT_SIZE" in
    ""|extra-small|small|medium|large|extra-large|extra-extra-large|extra-extra-extra-large|accessibility-medium|accessibility-large|accessibility-extra-large|accessibility-extra-extra-large|accessibility-extra-extra-extra-large) ;;
    *)
        printf '%s\n' 'COSIGN_STAGING_QA_CONTENT_SIZE must be a supported iOS Simulator content-size category.' >&2
        exit 1
        ;;
esac
if [ "$KEEP_SIMULATOR" = YES ] \
    && { { [ "$QA_ACCOUNT" != creator-youtube ] && [ "$QA_ACCOUNT" != creator-realtime-setup ]; } \
        || [ "$PROFILE_ONLY" != YES ]; }; then
    printf '%s\n' 'Keeping the Simulator is available only for focused creator-youtube or creator-realtime-setup Staging QA routes.' >&2
    exit 1
fi
if [ "$QA_ACCOUNT" = creator-friend-delivery ]; then
    if [ "$FRIEND_DELIVERY" != YES ] || [ "$PROFILE_ONLY" != YES ]; then
        printf '%s\n' 'creator-friend-delivery requires COSIGN_STAGING_QA_FRIEND_DELIVERY=YES and COSIGN_STAGING_QA_PROFILE_ONLY=YES.' >&2
        exit 1
    fi
elif [ "$FRIEND_DELIVERY" = YES ]; then
    printf '%s\n' 'COSIGN_STAGING_QA_FRIEND_DELIVERY=YES is only valid with COSIGN_STAGING_QA_ACCOUNT=creator-friend-delivery.' >&2
    exit 1
fi
if [ "$TEST_WITHOUT_BUILDING" = YES ] && [ "$PROFILE_ONLY" != YES ]; then
    printf '%s\n' 'Build-free Staging runs require COSIGN_STAGING_QA_PROFILE_ONLY=YES.' >&2
    exit 1
fi
if [ "$EXPECT_BRAND_DEAL_MESSAGE" = YES ] \
    && [ "$PROFILE_ONLY" != YES ]; then
    printf '%s\n' 'Brand deal-message acceptance is available only on focused Creator routes.' >&2
    exit 1
fi
if [ "$EXPECT_BRAND_DEAL_MESSAGE" = YES ] \
    && [ "$QA_ACCOUNT" != creator-apply-public-ugc ] \
    && [ "$QA_ACCOUNT" != creator-notifications ]; then
    printf '%s\n' 'Brand deal-message acceptance is available only on the focused Creator public UGC or notification route.' >&2
    exit 1
fi
if [ "$QA_ACCOUNT" = creator-deal-realtime ] \
    && { [ "$PROFILE_ONLY" != YES ] || [ "$EXPECT_BRAND_DEAL_MESSAGE" != NO ]; }; then
    printf '%s\n' 'creator-deal-realtime requires PROFILE_ONLY=YES and EXPECT_BRAND_DEAL_MESSAGE=NO.' >&2
    exit 1
fi
case "$DEAL_PAYMENT_RECORDS" in
    NO) ;;
    YES)
        if [ "$QA_ACCOUNT" != creator-reopen-public-ugc ] || [ "$PROFILE_ONLY" != YES ] \
            || [ "$EXPECT_BRAND_DEAL_MESSAGE" != NO ] || [ "$TEST_WITHOUT_BUILDING" != NO ]; then
            printf '%s\n' 'Deal Payment records require a fresh, focused read of the existing accepted Creator application.' >&2
            exit 1
        fi
        AUTH_TEST="testStagingCreatorReadsUnsignedDealPaymentRecords"
        ;;
    *) printf '%s\n' 'COSIGN_STAGING_QA_ENABLE_DEAL_PAYMENT_RECORDS must be YES or NO.' >&2; exit 1 ;;
esac
case "$PUBLIC_CONTENT_REPORTS" in
    NO) ;;
    YES)
        if [ "$QA_ACCOUNT" != creator-board ] || [ "$PROFILE_ONLY" != YES ] \
            || [ "$TEST_WITHOUT_BUILDING" != NO ]; then
            printf '%s\n' 'Public content reports require a fresh creator-board profile-only Staging run.' >&2
            exit 1
        fi
        AUTH_TEST="testStagingCreatorPublicContentReportsOpenAndCancel"
        ;;
    *) printf '%s\n' 'COSIGN_STAGING_QA_PUBLIC_CONTENT_REPORTS must be YES or NO.' >&2; exit 1 ;;
esac
case "$PUBLIC_CAMPAIGN_REPORT_SUBMIT" in
    NO) ;;
    YES)
        if [ "$PUBLIC_CONTENT_REPORTS" != YES ]; then
            printf '%s\n' 'The one-shot synthetic campaign report requires COSIGN_STAGING_QA_PUBLIC_CONTENT_REPORTS=YES.' >&2
            exit 1
        fi
        AUTH_TEST="testStagingCreatorSubmitsOnePinnedPublicCampaignReport"
        ;;
    *) printf '%s\n' 'COSIGN_STAGING_QA_PUBLIC_CAMPAIGN_REPORT_SUBMIT must be YES or NO.' >&2; exit 1 ;;
esac
case "$QA_ACCOUNT" in
    creator-analytics-preference-read|creator-deletion-hold-routes|creator-accepted-outreach)
        if [ "$PROFILE_ONLY" != YES ]; then
            printf '%s\n' "$QA_ACCOUNT requires COSIGN_STAGING_QA_PROFILE_ONLY=YES." >&2
            exit 1
        fi
        ;;
    creator-desk-card-standard|creator-desk-card-accessibility)
        if [ "$PROFILE_ONLY" != YES ]; then
            printf '%s\n' 'Creator Desk card visual checks require COSIGN_STAGING_QA_PROFILE_ONLY=YES.' >&2
            exit 1
        fi
        ;;
esac

if [ ! -f "$ENV_FILE" ]; then
    printf '%s\n' 'Missing Staging environment file; no test was run.' >&2
    exit 1
fi
if [ -e "$TEMP_SCHEME" ]; then
    printf '%s\n' 'A per-run Staging scheme already exists; no test was run.' >&2
    exit 1
fi
if [ -e "$GENERATED_CONFIG" ] || [ -e "$CONFIG_LOCK" ]; then
    printf '%s\n' 'Staging configuration is already in use; no test was run.' >&2
    exit 1
fi
if ! mkdir "$CONFIG_LOCK" 2>/dev/null; then
    printf '%s\n' 'Another Staging iOS operation is active; no test was run.' >&2
    exit 1
fi
umask 077
TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/cosign-staging-auth-ui.XXXXXX")
DERIVED_DATA_DIR="${COSIGN_STAGING_QA_DERIVED_DATA_PATH:-$TEMP_ROOT/DerivedData}"
TEMP_SIMULATOR_ID=""
PREEXISTING_BOOTED_SIMULATORS=""
CLEANUP_DONE=NO
mkdir -p "$DERIVED_DATA_DIR"
mkdir -p "$USER_SCHEME_DIR"
QA_CREDENTIALS_SOURCE="${QA_CREDENTIALS_SOURCE:-}"
cleanup() {
    if [ "$CLEANUP_DONE" = YES ]; then return; fi
    CLEANUP_DONE=YES
    if [ -f "$TEMP_SCHEME" ]; then rm -f "$TEMP_SCHEME"; fi
    if [ -n "$TEMP_SIMULATOR_ID" ]; then
        if [ "$KEEP_SIMULATOR" != YES ]; then
            xcrun simctl shutdown "$TEMP_SIMULATOR_ID" >/dev/null 2>&1 || true
            xcrun simctl delete "$TEMP_SIMULATOR_ID" >/dev/null 2>&1 || true
        fi
    fi
    if [ -n "$PREEXISTING_BOOTED_SIMULATORS" ]; then
        CURRENT_DEVICE_LIST="$TEMP_ROOT/devices-cleanup.json"
        if xcrun simctl list devices --json > "$CURRENT_DEVICE_LIST" 2>/dev/null; then
            for simulator_id in $PREEXISTING_BOOTED_SIMULATORS; do
                current_state=$(python3 - "$CURRENT_DEVICE_LIST" "$simulator_id" <<'PY'
import json
import subprocess
import sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
simulator_id = sys.argv[2]
for devices in data.get("devices", {}).values():
    for device in devices:
        if device.get("udid") == simulator_id:
            print(device.get("state", ""))
            raise SystemExit(0)
PY
                ) || current_state=""
                if [ "$current_state" != "Booted" ]; then
                    xcrun simctl boot "$simulator_id" >/dev/null 2>&1 || continue
                    xcrun simctl bootstatus "$simulator_id" -b >/dev/null 2>&1 || true
                fi
            done
        fi
    fi
    rm -f "$GENERATED_CONFIG"
    rmdir "$CONFIG_LOCK" 2>/dev/null || true
    rmdir "$USER_SCHEME_DIR" 2>/dev/null || true
    rmdir "$(dirname -- "$USER_SCHEME_DIR")" 2>/dev/null || true
    rmdir "$(dirname -- "$(dirname -- "$USER_SCHEME_DIR")")" 2>/dev/null || true
    rmdir "$(dirname -- "$(dirname -- "$(dirname -- "$USER_SCHEME_DIR")")")" 2>/dev/null || true
    rm -rf "$TEMP_ROOT"
}
trap cleanup EXIT
trap 'cleanup; exit 129' HUP
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM
cp "$SCHEME" "$TEMP_SCHEME"

# Parse only approved Staging variables; do not source dotenv as shell code,
# and never print the publishable key or QA credentials.
python3 - "$ENV_FILE" "$GENERATED_CONFIG" "$TEMP_ROOT/qa-credentials.json" "$EXPECTED_PROJECT_REF" "$EXPECTED_SUPABASE_URL" "$QA_EMAIL_VARIABLE" "$QA_PASSWORD_VARIABLE" "$QA_ACCOUNT" "$STRIPE_CONNECT_PREVIEW" "$INSTAGRAM_CONNECTION_PREVIEW" "$QA_CREDENTIALS_SOURCE" "$TEMP_ROOT/qa-friend-credentials.json" <<'PY'
from pathlib import Path
import json
import re
import stat
import sys
from urllib.parse import urlsplit

env_path, config_path, credentials_path, expected_ref, expected_url, email_name, password_name, qa_account, stripe_connect_preview, instagram_connection_preview, credentials_source, friend_credentials_path = sys.argv[1:]
wanted = {
    "NEXT_PUBLIC_SUPABASE_URL",
    "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY",
    email_name,
    password_name,
}
if instagram_connection_preview == "YES":
    wanted |= {"COSIGN_STAGING_QA_INSTAGRAM_APP_ID", "COSIGN_STAGING_QA_INSTAGRAM_CONFIG_ID"}
values = {}

try:
    for raw_line in Path(env_path).read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        name, value = line.split("=", 1)
        name = name.strip()
        if name not in wanted:
            continue
        value = value.strip()
        if value.startswith(("'", '"')):
            quote = value[0]
            if len(value) < 2 or value[-1] != quote:
                raise ValueError("invalid quoted value")
            value = value[1:-1]
        else:
            value = value.split(" #", 1)[0].strip()
        if name in values:
            raise ValueError("duplicate required value")
        values[name] = value

    friend_fixture = None
    if qa_account in {"creator-realtime-recipient", "creator-realtime-setup", "creator-friend-delivery"}:
        expected_source = Path(env_path).resolve().parent.parent / ".qa-local" / "cosign-realtime-qa.json"
        source = Path(credentials_source).resolve(strict=True)
        if source != expected_source.resolve(strict=True):
            raise ValueError("unexpected local QA credential source")
        if stat.S_IMODE(source.stat().st_mode) & 0o077:
            raise ValueError("local QA credential file permissions are too broad")
        fixture = json.loads(source.read_text(encoding="utf-8"))
        if qa_account == "creator-friend-delivery":
            friend_fixture = fixture
        else:
            values[email_name] = fixture.get("email", "")
            values[password_name] = fixture.get("password", "")
    elif credentials_source:
        raise ValueError("credential-file input is not allowed for this QA route")

    email = values.get(email_name, "")
    email_local, email_separator, email_domain = email.lower().rpartition("@")
    valid_qa_email = email_separator == "@" and email_domain == "example.test"
    if qa_account in {"creator-clear-deletion", "creator-clear-deletion-recovery"}:
        # The reversible deletion route must use its dedicated fixture, never
        # whichever synthetic Staging account happens to be in the env file.
        valid_qa_email = (
            valid_qa_email
            and "clear" in email_local
            and "delet" in email_local
        )
    if qa_account in {"creator-board", "creator-friend-delivery", "creator-deletion-hold-routes", "creator-accepted-outreach"}:
        valid_qa_email = (
            valid_qa_email
            and email_local.startswith("creator.qa.")
        )
    if qa_account in {"creator-realtime-recipient", "creator-realtime-setup"}:
        valid_qa_email = email.lower() == "creator.realtime.qa@example.test"
    if set(values) != wanted or not valid_qa_email:
        raise ValueError("required Staging-only values are missing or invalid")
    expected_stripe_connect_preview = "YES" if qa_account == "creator-stripe-connect" else "NO"
    if stripe_connect_preview != expected_stripe_connect_preview:
        raise ValueError("Stripe Test Connect is available only for its focused Staging QA route")
    youtube_connection_preview = "YES" if qa_account == "creator-youtube" else "NO"
    expected_instagram_connection_preview = "YES" if qa_account == "creator-realtime-setup" else "NO"
    if instagram_connection_preview != expected_instagram_connection_preview:
        raise ValueError("Instagram connection preview is available only for the focused incomplete Creator setup route")
    instagram_app_id = values.get("COSIGN_STAGING_QA_INSTAGRAM_APP_ID", "")
    instagram_config_id = values.get("COSIGN_STAGING_QA_INSTAGRAM_CONFIG_ID", "")
    if instagram_connection_preview == "YES" and (
        not re.fullmatch(r"[0-9]{5,32}", instagram_app_id)
        or not re.fullmatch(r"[0-9]{5,32}", instagram_config_id)
    ):
        raise ValueError("Instagram connection preview requires valid public Meta app and config IDs")
    url = values["NEXT_PUBLIC_SUPABASE_URL"]
    parsed = urlsplit(url)
    if (url != expected_url or parsed.scheme != "https"
            or parsed.hostname != f"{expected_ref}.supabase.co"
            or parsed.username is not None or parsed.password is not None
            or parsed.port is not None or parsed.path not in ("", "/")
            or parsed.query or parsed.fragment):
        raise ValueError("backend URL is not the approved Staging project")
    key = values["NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"]
    if not re.fullmatch(r"sb_publishable_[A-Za-z0-9_-]+", key):
        raise ValueError("Staging key is not publishable")

    Path(config_path).write_text(
        "COSIGN_BACKEND_ENVIRONMENT = staging\n"
        "COSIGN_SUPABASE_STAGING_URL_PREFIX = https:/\n"
        "COSIGN_SUPABASE_STAGING_URL_SEPARATOR = /\n"
        "COSIGN_SUPABASE_URL = $(COSIGN_SUPABASE_STAGING_URL_PREFIX)"
        "$(COSIGN_SUPABASE_STAGING_URL_SEPARATOR)"
        f"{expected_ref}.supabase.co\n"
        f"COSIGN_SUPABASE_PUBLISHABLE_KEY = {key}\n"
        "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW = YES\n"
        f"COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW = {stripe_connect_preview}\n"
        f"COSIGN_INSTAGRAM_CONNECTION_ENABLED = {instagram_connection_preview}\n"
        f"COSIGN_INSTAGRAM_APP_ID = {instagram_app_id or 'UNCONFIGURED-COSIGN-INSTAGRAM-APP-ID'}\n"
        f"COSIGN_INSTAGRAM_CONFIG_ID = {instagram_config_id or 'UNCONFIGURED-COSIGN-INSTAGRAM-CONFIG-ID'}\n"
        f"COSIGN_YOUTUBE_CONNECTION_ENABLED = {youtube_connection_preview}\n"
        "COSIGN_YOUTUBE_PERFORMANCE_ENABLED = NO\n"
        "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED = NO\n"
        "COSIGN_SITE_ORIGIN =\n",
        encoding="utf-8",
    )
    credentials = {
        "email": values[email_name],
        "password": values[password_name],
    }
    if qa_account in {"brand-deletion-reconciliation", "creator-clear-deletion", "creator-clear-deletion-recovery"}:
        credentials["deletionPublishableKey"] = key
    Path(credentials_path).write_text(json.dumps(credentials), encoding="utf-8")
    if qa_account == "creator-friend-delivery":
        recipient_email = friend_fixture.get("email", "") if isinstance(friend_fixture, dict) else ""
        recipient_password = friend_fixture.get("password", "") if isinstance(friend_fixture, dict) else ""
        if recipient_email.lower() != "creator.realtime.qa@example.test" or not recipient_password:
            raise ValueError("recipient fixture is not the approved synthetic Creator")
        Path(friend_credentials_path).write_text(json.dumps({
            "requester_email": values[email_name],
            "requester_password": values[password_name],
            "recipient_email": recipient_email,
            "recipient_password": recipient_password,
        }), encoding="utf-8")
    elif Path(friend_credentials_path).exists():
        raise ValueError("unexpected friend credential output")
except Exception:
    print("Could not prepare a Staging-only QA run; check the local Staging variables without sharing their values.", file=sys.stderr)
    sys.exit(1)
PY

DEVICE_LIST="$TEMP_ROOT/devices.json"
xcrun simctl list devices --json > "$DEVICE_LIST"
PREEXISTING_BOOTED_SIMULATORS=$(python3 - "$DEVICE_LIST" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
for devices in data.get("devices", {}).values():
    for device in devices:
        if device.get("state") == "Booted" and device.get("udid"):
            print(device["udid"])
PY
)
xcrun simctl list devicetypes --json > "$TEMP_ROOT/device-types.json"
SIMULATOR_SELECTION=$(python3 - "$DEVICE_LIST" "$TEMP_ROOT/device-types.json" <<'PY'
import json
import subprocess
import sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
type_data = json.load(open(sys.argv[2], encoding="utf-8"))
preferred_names = (
    "Cosign iPhone 17 Pro",
    "iPhone 18 Pro",
    "iPhone Air",
    "iPhone 16",
)
matches = [(runtime, device)
           for runtime, devices in data.get("devices", {}).items()
           for device in devices
           if device.get("name") in preferred_names
           and device.get("isAvailable", True)]
if not matches:
    # Keep the fallback on a conventional phone. Experimental/foldable
    # simulators such as iPhone Duo can report themselves as iPhone devices,
    # but their viewport is not representative of the supported phone layout.
    nonstandard_tokens = ("duo", "fold", "flip")
    iphone_types = {
        device_type.get("identifier")
        for device_type in type_data.get("devicetypes", [])
        if device_type.get("productFamily") == "iPhone"
        and not any(token in device_type.get("name", "").lower()
                    for token in nonstandard_tokens)
    }
    matches = [(runtime, device)
               for runtime, devices in data.get("devices", {}).items()
               for device in devices
               if device.get("isAvailable", True)
               and device.get("deviceTypeIdentifier") in iphone_types]
    if not matches:
        # A temporary conventional iPhone can still be created when the
        # machine has the runtime/device type installed but no persistent
        # iPhone Simulator instance. Do not fall back to a Duo/foldable.
        runtime_data = json.loads(subprocess.check_output(
            ["xcrun", "simctl", "list", "runtimes", "--json"], text=True
        ))
        runtimes = sorted(
            [runtime for runtime in runtime_data.get("runtimes", [])
             if runtime.get("isAvailable") and runtime.get("platform") == "iOS"],
            key=lambda runtime: tuple(int(part) for part in runtime.get("version", "0").split(".")),
            reverse=True,
        )
        for runtime in runtimes:
            supported = [device_type for device_type in runtime.get("supportedDeviceTypes", [])
                         if device_type.get("productFamily") == "iPhone"
                         and device_type.get("identifier") in iphone_types]
            if supported:
                preferred_type = min(
                    supported,
                    key=lambda device_type: preferred_names.index(device_type["name"])
                    if device_type.get("name") in preferred_names else len(preferred_names),
                )
                print(runtime["identifier"])
                print(preferred_type["name"])
                print(preferred_type["identifier"])
                sys.exit(0)
        sys.exit("No conventional iPhone Simulator runtime is installed; refusing to run layout checks on a foldable/nonstandard device.")
    matches.sort(key=lambda item: item[0], reverse=True)
else:
    preferred_name = min((device["name"] for _, device in matches),
                         key=preferred_names.index)
    matches = [(runtime, device) for runtime, device in matches
               if device.get("name") == preferred_name]
    matches.sort(key=lambda item: item[0], reverse=True)
runtime, device = matches[0]
print(runtime)
print(device["name"])
print(device["deviceTypeIdentifier"])
PY
)
SIMULATOR_RUNTIME=$(printf '%s\n' "$SIMULATOR_SELECTION" | sed -n '1p')
SIMULATOR_NAME=$(printf '%s\n' "$SIMULATOR_SELECTION" | sed -n '2p')
SIMULATOR_TYPE=$(printf '%s\n' "$SIMULATOR_SELECTION" | sed -n '3p')
TEMP_SIMULATOR_ID=$(xcrun simctl create "Cosign Staging Auth QA $$" "$SIMULATOR_TYPE" "$SIMULATOR_RUNTIME")
xcrun simctl boot "$TEMP_SIMULATOR_ID"
python3 - "$TEMP_SIMULATOR_ID" <<'PY'
import json
import subprocess
import sys
import time

simulator_id = sys.argv[1]
deadline = time.monotonic() + 90
while time.monotonic() < deadline:
    try:
        result = subprocess.run(
            ["xcrun", "simctl", "list", "devices", "--json"],
            check=True, capture_output=True, text=True, timeout=10,
        )
        devices = json.loads(result.stdout).get("devices", {})
        matching = [device for group in devices.values() for device in group
                    if device.get("udid") == simulator_id]
        if len(matching) == 1 and matching[0].get("state") == "Booted":
            break
    except (subprocess.SubprocessError, json.JSONDecodeError):
        pass
    time.sleep(1)
else:
    sys.exit("The temporary Staging UI-test simulator did not finish booting.")
PY
if [ -n "$CONTENT_SIZE" ]; then
    xcrun simctl ui "$TEMP_SIMULATOR_ID" content_size "$CONTENT_SIZE"
    printf 'Configured temporary Simulator content size: %s\n' "$CONTENT_SIZE"
fi

# Insert a credential-file path, never a secret value, into a private
# per-run test scheme. The shared project scheme is never modified.
python3 - "$TEMP_SCHEME" "$TEMP_ROOT/qa-credentials.json" "$EXPECT_BRAND_DEAL_MESSAGE" "$ANALYTICS_RESTORE_TO" "$FRIEND_DELIVERY" "$TEMP_ROOT/qa-friend-credentials.json" "$EXPORT_FILES_DESTINATION" "$DELETION_DEAL_HOLD" <<'PY'
import sys
import xml.etree.ElementTree as ET

scheme_path, credentials_path, expect_brand_deal_message, analytics_restore_to, friend_delivery, friend_credentials_path, export_files, deletion_deal_hold = sys.argv[1:]
tree = ET.parse(scheme_path)
root = tree.getroot()
test_action = root.find("TestAction")
if test_action is None:
    raise SystemExit("The QA scheme has no TestAction; no tests were started.")
test_action.set("shouldUseLaunchSchemeArgsEnv", "NO")

environment = test_action.find("EnvironmentVariables")
if environment is None:
    environment = ET.Element("EnvironmentVariables")
    arguments = test_action.find("CommandLineArguments")
    insert_at = list(test_action).index(arguments) if arguments is not None else len(test_action)
    test_action.insert(insert_at, environment)
for item in list(environment):
    if item.get("key") in {
        "COSIGN_QA_CREDENTIALS_FILE",
        "COSIGN_STAGING_QA_EXPECT_BRAND_DEAL_MESSAGE",
        "COSIGN_STAGING_QA_ANALYTICS_RESTORE_TO",
        "COSIGN_STAGING_QA_FRIEND_DELIVERY",
        "COSIGN_QA_FRIEND_CREDENTIALS_FILE",
        "COSIGN_STAGING_QA_EXPORT_FILES_DESTINATION",
        "COSIGN_STAGING_QA_DELETION_DEAL_HOLD",
    }:
        environment.remove(item)
ET.SubElement(environment, "EnvironmentVariable", {
    "key": "COSIGN_QA_CREDENTIALS_FILE",
    "value": credentials_path,
    "isEnabled": "YES",
})
ET.SubElement(environment, "EnvironmentVariable", {
    "key": "COSIGN_STAGING_QA_EXPECT_BRAND_DEAL_MESSAGE",
    "value": expect_brand_deal_message,
    "isEnabled": "YES",
})
if analytics_restore_to:
    ET.SubElement(environment, "EnvironmentVariable", {
        "key": "COSIGN_STAGING_QA_ANALYTICS_RESTORE_TO",
        "value": analytics_restore_to,
        "isEnabled": "YES",
    })
if friend_delivery == "YES":
    ET.SubElement(environment, "EnvironmentVariable", {
        "key": "COSIGN_QA_FRIEND_CREDENTIALS_FILE",
        "value": friend_credentials_path,
        "isEnabled": "YES",
    })
if export_files == "YES":
    ET.SubElement(environment, "EnvironmentVariable", {
        "key": "COSIGN_STAGING_QA_EXPORT_FILES_DESTINATION",
        "value": "YES",
        "isEnabled": "YES",
    })
if deletion_deal_hold == "YES":
    ET.SubElement(environment, "EnvironmentVariable", {
        "key": "COSIGN_STAGING_QA_DELETION_DEAL_HOLD",
        "value": "YES",
        "isEnabled": "YES",
    })
arguments = test_action.find("CommandLineArguments")
if arguments is None:
    arguments = ET.SubElement(test_action, "CommandLineArguments")
for item in list(arguments):
    if item.get("argument", "").startswith((
        "--cosign-qa-credentials-file=", "--cosign-qa-friend-credentials-file="
    )):
        arguments.remove(item)
ET.SubElement(arguments, "CommandLineArgument", {
    "argument": f"--cosign-qa-credentials-file={credentials_path}",
    "isEnabled": "YES",
})
tree.write(scheme_path, encoding="UTF-8", xml_declaration=True)
PY

# The temporary simulator starts with an empty Keychain, so a prior local
# session cannot change the signed-out check. The user's booted simulator stays
# untouched; cleanup() deletes this temporary device.
SIGNED_OUT_BUNDLE="$TEMP_ROOT/SignedOutUITest.xcresult"
AUTH_BUNDLE="$TEMP_ROOT/ConfirmedStagingAuthUITest.xcresult"
SIGNED_OUT_LOG="$TEMP_ROOT/signed-out.log"
AUTH_LOG="$TEMP_ROOT/confirmed-auth.log"
BOARD_BUILD_LOG="$TEMP_ROOT/creator-board-build.log"
AUTH_BUILD_LOG="$TEMP_ROOT/auth-build.log"
validate_staging_bundle_flags() {
    python3 - "$DERIVED_DATA_DIR/Build/Products/Preview-iphonesimulator/Cosign.app/Info.plist" "$STRIPE_CONNECT_PREVIEW" "$DEAL_PAYMENT_RECORDS" "$QA_ACCOUNT" "$SUPPORT_TICKETS_PREVIEW" "$PUBLIC_CONTENT_REPORTS" "$EXPECTED_SUPABASE_URL" "$EXPORT_FILES_DESTINATION" "$DELETION_DEAL_HOLD" <<'PY'
from pathlib import Path
import plistlib
import sys

info_path = Path(sys.argv[1])
try:
    settings = plistlib.loads(info_path.read_bytes())
except Exception as error:
    print(f"Could not verify the Staging QA app's build flags: {error}", file=sys.stderr)
    raise SystemExit(1)
flags = [
    ("COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW", sys.argv[2]),
    ("COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS", sys.argv[3]),
    ("COSIGN_ENABLE_CONTENT_REPORTS_PREVIEW", sys.argv[6]),
]
if sys.argv[4] == "creator-deletion-hold-routes":
    flags.append(("COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW", sys.argv[5]))
if "YES" in (sys.argv[6], sys.argv[8], sys.argv[9]):
    flags.extend([
        ("COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN", "NO"),
        ("COSIGN_BACKEND_ENVIRONMENT", "staging"),
        ("COSIGN_SUPABASE_URL", sys.argv[7]),
    ])
if "YES" in (sys.argv[8], sys.argv[9]):
    flags.append(("COSIGN_ENABLE_IOS_PUSH_REGISTRATION", "NO"))
if sys.argv[9] == "YES":
    flags.append(("COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW", "YES"))
for flag, expected in flags:
    actual = settings.get(flag, "NO") if flag == "COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS" else settings.get(flag)
    if actual != expected:
        print(
            f"Staging QA app {flag} mismatch: expected {expected}, found {actual!r}; refusing to launch this route.",
            file=sys.stderr,
        )
        raise SystemExit(1)
    print(f"Verified Staging QA app Info.plist: {flag}={expected}.")
PY
}
if [ "$FRIEND_DELIVERY" = YES ]; then
    export COSIGN_QA_FRIEND_CREDENTIALS_FILE="$TEMP_ROOT/qa-friend-credentials.json"
else
    unset COSIGN_QA_FRIEND_CREDENTIALS_FILE || true
fi
set +e
if [ "$PROFILE_ONLY" = YES ]; then
    if [ "$QA_ACCOUNT" = creator-board ] \
        || [ "$QA_ACCOUNT" = creator-desk-card-standard ] \
        || [ "$QA_ACCOUNT" = creator-desk-card-accessibility ]; then
        set --
        if [ "$PUBLIC_CONTENT_REPORTS" = YES ]; then
            set -- COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO
        fi
        if [ "$TEST_WITHOUT_BUILDING" != YES ]; then
            COSIGN_QA_CREDENTIALS_FILE="$TEMP_ROOT/qa-credentials.json" xcodebuild build-for-testing "$@" \
                -project "$REPO_ROOT/ios/Cosign.xcodeproj" \
                -scheme "$TEMP_SCHEME_NAME" \
                -configuration Preview \
                -destination "platform=iOS Simulator,id=$TEMP_SIMULATOR_ID" \
                -derivedDataPath "$DERIVED_DATA_DIR" \
                -parallel-testing-enabled NO \
                "-only-testing:CosignUITests/$AUTH_TEST_CLASS/$AUTH_TEST" \
                ONLY_ACTIVE_ARCH=YES \
                CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
                COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW="$STRIPE_CONNECT_PREVIEW" \
                COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS="$DEAL_PAYMENT_RECORDS" \
                COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES \
                COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW="$SUPPORT_TICKETS_PREVIEW" \
                COSIGN_ENABLE_CONTENT_REPORTS_PREVIEW="$PUBLIC_CONTENT_REPORTS" \
                COSIGN_ENABLE_BOARD_PREVIEW=YES \
                >"$BOARD_BUILD_LOG" 2>&1
            BOARD_BUILD_STATUS=$?
        else
            BOARD_BUILD_STATUS=0
        fi
        if [ "$BOARD_BUILD_STATUS" -eq 0 ]; then
            BOARD_INFO_STATUS=$(python3 - "$DERIVED_DATA_DIR" <<'PY'
from pathlib import Path
import plistlib
import sys

products = Path(sys.argv[1]) / "Build" / "Products"
info_path = products / "Preview-iphonesimulator" / "Cosign.app" / "Info.plist"
try:
    info = plistlib.loads(info_path.read_bytes())
except Exception:
    print("missing")
else:
    print("YES" if info.get("COSIGN_ENABLE_BOARD_PREVIEW") == "YES" else "NO")
PY
            )
            if [ "$BOARD_INFO_STATUS" = YES ] && validate_staging_bundle_flags; then
                printf '%s\n' 'Verified built Staging UI-test app Info.plist: COSIGN_ENABLE_BOARD_PREVIEW=YES.'
                COSIGN_QA_CREDENTIALS_FILE="$TEMP_ROOT/qa-credentials.json" xcodebuild test-without-building "$@" \
                    -collect-test-diagnostics never \
                    -project "$REPO_ROOT/ios/Cosign.xcodeproj" \
                    -scheme "$TEMP_SCHEME_NAME" \
                    -configuration Preview \
                    -destination "platform=iOS Simulator,id=$TEMP_SIMULATOR_ID" \
                    -derivedDataPath "$DERIVED_DATA_DIR" \
                    -resultBundlePath "$AUTH_BUNDLE" \
                    -parallel-testing-enabled NO \
                    "-only-testing:CosignUITests/$AUTH_TEST_CLASS/$AUTH_TEST" \
                    ONLY_ACTIVE_ARCH=YES \
                    CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
                    COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW="$STRIPE_CONNECT_PREVIEW" \
                    COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS="$DEAL_PAYMENT_RECORDS" \
                    COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES \
                    COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW="$SUPPORT_TICKETS_PREVIEW" \
                    COSIGN_ENABLE_CONTENT_REPORTS_PREVIEW="$PUBLIC_CONTENT_REPORTS" \
                    COSIGN_ENABLE_BOARD_PREVIEW=YES \
                    >"$AUTH_LOG" 2>&1
                AUTH_STATUS=$?
            else
                printf '%s\n' "Board QA app did not build with COSIGN_ENABLE_BOARD_PREVIEW=YES (Info.plist value: $BOARD_INFO_STATUS)." >"$AUTH_LOG"
                AUTH_STATUS=1
            fi
        else
            cp "$BOARD_BUILD_LOG" "$AUTH_LOG"
            AUTH_STATUS=$BOARD_BUILD_STATUS
        fi
    else
        if [ "$TEST_WITHOUT_BUILDING" = YES ]; then
            if validate_staging_bundle_flags; then
                COSIGN_QA_CREDENTIALS_FILE="$TEMP_ROOT/qa-credentials.json" xcodebuild test-without-building \
                    -collect-test-diagnostics never \
                    -project "$REPO_ROOT/ios/Cosign.xcodeproj" \
                    -scheme "$TEMP_SCHEME_NAME" \
                    -configuration Preview \
                    -destination "platform=iOS Simulator,id=$TEMP_SIMULATOR_ID" \
                    -derivedDataPath "$DERIVED_DATA_DIR" \
                    -resultBundlePath "$AUTH_BUNDLE" \
                    -parallel-testing-enabled NO \
                    "-only-testing:CosignUITests/$AUTH_TEST_CLASS/$AUTH_TEST" \
                    ONLY_ACTIVE_ARCH=YES \
                    CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
                    COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW="$STRIPE_CONNECT_PREVIEW" \
                    COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS="$DEAL_PAYMENT_RECORDS" \
                    COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES \
                    COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW="$SUPPORT_TICKETS_PREVIEW" \
                    >"$AUTH_LOG" 2>&1
                AUTH_STATUS=$?
            else
                printf '%s\n' 'The cached Staging QA app has unexpected build flags; the route was not launched.' >"$AUTH_LOG"
                AUTH_STATUS=1
            fi
        else
            set --
            if [ "$EXPORT_FILES_DESTINATION" = YES ] || [ "$DELETION_DEAL_HOLD" = YES ]; then
                set -- COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO COSIGN_ENABLE_IOS_PUSH_REGISTRATION=NO
            fi
            COSIGN_QA_CREDENTIALS_FILE="$TEMP_ROOT/qa-credentials.json" xcodebuild build-for-testing "$@" \
                -project "$REPO_ROOT/ios/Cosign.xcodeproj" \
                -scheme "$TEMP_SCHEME_NAME" \
                -configuration Preview \
                -destination "platform=iOS Simulator,id=$TEMP_SIMULATOR_ID" \
                -derivedDataPath "$DERIVED_DATA_DIR" \
                -parallel-testing-enabled NO \
                "-only-testing:CosignUITests/$AUTH_TEST_CLASS/$AUTH_TEST" \
                ONLY_ACTIVE_ARCH=YES \
                CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
                COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW="$STRIPE_CONNECT_PREVIEW" \
                COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS="$DEAL_PAYMENT_RECORDS" \
                COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES \
                COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW="$SUPPORT_TICKETS_PREVIEW" \
                >"$AUTH_BUILD_LOG" 2>&1
            AUTH_BUILD_STATUS=$?
            if [ "$AUTH_BUILD_STATUS" -eq 0 ] && validate_staging_bundle_flags; then
                COSIGN_QA_CREDENTIALS_FILE="$TEMP_ROOT/qa-credentials.json" xcodebuild test-without-building \
                    -collect-test-diagnostics never \
                    -project "$REPO_ROOT/ios/Cosign.xcodeproj" \
                    -scheme "$TEMP_SCHEME_NAME" \
                    -configuration Preview \
                    -destination "platform=iOS Simulator,id=$TEMP_SIMULATOR_ID" \
                    -derivedDataPath "$DERIVED_DATA_DIR" \
                    -resultBundlePath "$AUTH_BUNDLE" \
                    -parallel-testing-enabled NO \
                    "-only-testing:CosignUITests/$AUTH_TEST_CLASS/$AUTH_TEST" \
                    ONLY_ACTIVE_ARCH=YES \
                    CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
                    COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW="$STRIPE_CONNECT_PREVIEW" \
                    COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS="$DEAL_PAYMENT_RECORDS" \
                    COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES \
                    COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW="$SUPPORT_TICKETS_PREVIEW" \
                    >"$AUTH_LOG" 2>&1
                AUTH_STATUS=$?
            else
                if [ "$AUTH_BUILD_STATUS" -ne 0 ]; then
                    cp "$AUTH_BUILD_LOG" "$AUTH_LOG"
                else
                    printf '%s\n' 'The Staging QA app has unexpected build flags; the route was not launched.' >"$AUTH_LOG"
                fi
                AUTH_STATUS=1
            fi
        fi
    fi
    SIGNED_OUT_STATUS=0
else
    xcodebuild test \
        -collect-test-diagnostics never \
        -project "$REPO_ROOT/ios/Cosign.xcodeproj" \
        -scheme "$TEMP_SCHEME_NAME" \
        -configuration Preview \
        -destination "platform=iOS Simulator,id=$TEMP_SIMULATOR_ID" \
        -derivedDataPath "$DERIVED_DATA_DIR" \
        -resultBundlePath "$SIGNED_OUT_BUNDLE" \
        -parallel-testing-enabled NO \
        -only-testing:CosignUITests/NativeOnboardingFlowUITests/testSignedOutLaunchLeadsToEmailEntryWithoutProductDemo \
        ONLY_ACTIVE_ARCH=YES \
        CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
        COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW="$STRIPE_CONNECT_PREVIEW" \
        COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS="$DEAL_PAYMENT_RECORDS" \
        COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES \
        COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW="$SUPPORT_TICKETS_PREVIEW" \
        >"$SIGNED_OUT_LOG" 2>&1
    SIGNED_OUT_STATUS=$?
    if [ "$SIGNED_OUT_STATUS" -eq 0 ] && validate_staging_bundle_flags; then
        COSIGN_QA_CREDENTIALS_FILE="$TEMP_ROOT/qa-credentials.json" xcodebuild test-without-building \
        -collect-test-diagnostics never \
        -project "$REPO_ROOT/ios/Cosign.xcodeproj" \
        -scheme "$TEMP_SCHEME_NAME" \
        -configuration Preview \
        -destination "platform=iOS Simulator,id=$TEMP_SIMULATOR_ID" \
        -derivedDataPath "$DERIVED_DATA_DIR" \
        -resultBundlePath "$AUTH_BUNDLE" \
        -parallel-testing-enabled NO \
            "-only-testing:CosignUITests/$AUTH_TEST_CLASS/$AUTH_TEST" \
            COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW="$STRIPE_CONNECT_PREVIEW" \
            COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS="$DEAL_PAYMENT_RECORDS" \
            CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- >"$AUTH_LOG" 2>&1
        AUTH_STATUS=$?
    else
        printf '%s\n' 'The Staging QA app has unexpected build flags; the authenticated route was not launched.' >"$AUTH_LOG"
        AUTH_STATUS=1
    fi
fi
set -e

if [ "$EXPORT_FILES_DESTINATION" = YES ] && [ "$AUTH_STATUS" -eq 0 ]; then
    EXPORT_APP_CONTAINER=$(xcrun simctl get_app_container "$TEMP_SIMULATOR_ID" "$BUNDLE_ID" data)
    python3 - "$AUTH_LOG" "$TEMP_SIMULATOR_ID" "$EXPORT_APP_CONTAINER" <<'PY'
import os
import re
import sys
import time
from pathlib import Path

log = Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace").splitlines()
for marker in ("QA_ACCOUNT_EXPORT_FILES_PICKER_READY", "QA_ACCOUNT_EXPORT_FILES_PICKER_CANCELLED"):
    if sum(line.strip() == marker for line in log) != 1:
        raise SystemExit("The native Files destination did not record one verified open and one cancellation.")
print("Native Files destination showed its JSON filename and Save action, then cancelled.")

device_data = Path(sys.argv[3]).resolve().parents[3]
if device_data.name != "data" or device_data.parent.name.casefold() != sys.argv[2].casefold():
    raise SystemExit("Could not verify the disposable Simulator's Files storage scope.")
export_filename = re.compile(r"^cosign account data-.*\.json$", re.IGNORECASE)
deadline = time.monotonic() + 8
while True:
    remains = any(export_filename.fullmatch(name)
                  for directory in (device_data / "Containers", device_data / "Media")
                  for _, _, names in os.walk(directory) for name in names)
    if not remains:
        print("No managed export JSON filename remained in the disposable Simulator's app or Files storage.")
        break
    if time.monotonic() >= deadline:
        raise SystemExit("A managed export JSON filename remained after the native cancellation.")
    time.sleep(0.5)
PY
fi

if [ "$PUBLIC_CAMPAIGN_REPORT_SUBMIT" = YES ] && [ -f "$AUTH_LOG" ]; then
    python3 - "$AUTH_LOG" <<'PY'
from pathlib import Path
import sys

lines = Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace").splitlines()
if any(line.strip() == "QA_PUBLIC_CAMPAIGN_REPORT_SEND_TAP_STARTED" for line in lines):
    print("One-shot native campaign report Send tap started.")
else:
    print("The native campaign report test did not record a Send tap.")
PY
fi

KEEP_EVIDENCE="${COSIGN_STAGING_QA_KEEP_EVIDENCE:-NO}"
case "$KEEP_EVIDENCE" in
    YES)
        EVIDENCE_DIR=$(mktemp -d "$REPO_ROOT/ui/evidence/ios-staging-auth-ui.XXXXXX")
        ;;
    NO)
        EVIDENCE_DIR="$TEMP_ROOT/evidence"
        mkdir -p "$EVIDENCE_DIR"
        ;;
    *)
        printf '%s\n' 'COSIGN_STAGING_QA_KEEP_EVIDENCE must be YES or NO.' >&2
        exit 1
        ;;
esac
for label in signed-out confirmed-auth; do
    case "$label" in
        signed-out) bundle="$SIGNED_OUT_BUNDLE" ;;
        confirmed-auth) bundle="$AUTH_BUNDLE" ;;
    esac
    if [ "$EXPORT_FILES_DESTINATION" != YES ] && [ -d "$bundle" ]; then
        mkdir -p "$EVIDENCE_DIR/$label"
        xcrun xcresulttool export attachments \
            --path "$bundle" \
            --output-path "$EVIDENCE_DIR/$label" \
            --filter '*.png' >/dev/null
    fi
done
if [ "$KEEP_EVIDENCE" = YES ]; then
    printf 'Retained simulator captures at %s\n' "$EVIDENCE_DIR"
else
    printf '%s\n' 'Simulator captures are temporary and will be removed at cleanup.'
fi

if [ "$KEEP_SIMULATOR" = YES ]; then
    if [ "$SIGNED_OUT_STATUS" -eq 0 ] && [ "$AUTH_STATUS" -eq 0 ]; then
        printf 'Kept the Staging QA Simulator booted for manual OAuth review: %s\n' "$TEMP_SIMULATOR_ID"
        xcrun simctl launch "$TEMP_SIMULATOR_ID" "$BUNDLE_ID" >/dev/null 2>&1 || true
        open -a Simulator --args -CurrentDeviceUDID "$TEMP_SIMULATOR_ID" >/dev/null 2>&1 || true
    else
        KEEP_SIMULATOR=NO
        printf '%s\n' 'The focused Staging sign-in check failed; the temporary Simulator will be removed.' >&2
    fi
fi

if [ "$SIGNED_OUT_STATUS" -ne 0 ] || [ "$AUTH_STATUS" -ne 0 ]; then
    if [ "$KEEP_EVIDENCE" = YES ] && [ -d "$AUTH_BUNDLE" ]; then
        ACTIVITY_LOG="$TEMP_ROOT/confirmed-auth-activities.json"
        if xcrun xcresulttool get test-results activities \
            --path "$AUTH_BUNDLE" \
            --test-id "test://com.apple.xcode/Cosign/CosignUITests/NativeOnboardingFlowUITests/$AUTH_TEST" \
            > "$ACTIVITY_LOG" 2>/dev/null; then
            python3 - "$ACTIVITY_LOG" "$TEMP_ROOT/qa-credentials.json" "$TEMP_ROOT/qa-friend-credentials.json" <<'PY'
import json
import sys
from pathlib import Path

tree = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
credentials = []
for path in sys.argv[2:]:
    if Path(path).exists():
        credentials.append(json.loads(Path(path).read_text(encoding="utf-8")))
titles = []

def visit(node):
    if isinstance(node, dict):
        title = node.get("title")
        if isinstance(title, str):
            for credential_set in credentials:
                for value in credential_set.values():
                    if isinstance(value, str) and value:
                        title = title.replace(value, "[REDACTED]")
            titles.append(title)
        for child in node.values():
            visit(child)
    elif isinstance(node, list):
        for child in node:
            visit(child)

visit(tree)
print("Authenticated UI activity trail:")
print("\n".join(titles[-35:]))
PY
        fi
    fi
    python3 - "$SIGNED_OUT_LOG" "$AUTH_LOG" "$TEMP_ROOT/qa-credentials.json" "$PROFILE_ONLY" "$TEMP_ROOT/qa-friend-credentials.json" <<'PY'
from pathlib import Path
import json
import re
import sys

credential_sets = [json.loads(Path(sys.argv[3]).read_text(encoding="utf-8"))]
friend_credentials = Path(sys.argv[5])
if friend_credentials.exists():
    credential_sets.append(json.loads(friend_credentials.read_text(encoding="utf-8")))
all_matches = []
log_paths = sys.argv[2:3] if sys.argv[4] == "YES" else sys.argv[1:3]
for log_path in log_paths:
    log = Path(log_path).read_text(encoding="utf-8", errors="replace")
    for credential_set in credential_sets:
        for value in credential_set.values():
            if isinstance(value, str) and value:
                log = log.replace(value, "[REDACTED]")
    all_matches.extend(line for line in log.splitlines()
                       if re.search(r"(error:|failed|skipped|Skipping|Testing failed|BUILD FAILED|TEST FAILED)", line, re.I))
print("\n".join(all_matches[-40:]) if all_matches else "Xcode UI test run failed; see the local Xcode result details.")
PY
    exit 1
fi

SIGNED_OUT_SUMMARY="$TEMP_ROOT/signed-out-summary.json"
AUTH_SUMMARY="$TEMP_ROOT/confirmed-auth-summary.json"
EXPECTED_TESTS=1
if [ "$PROFILE_ONLY" != YES ]; then
    xcrun xcresulttool get test-results summary --path "$SIGNED_OUT_BUNDLE" > "$SIGNED_OUT_SUMMARY"
    EXPECTED_TESTS=2
fi
xcrun xcresulttool get test-results summary --path "$AUTH_BUNDLE" > "$AUTH_SUMMARY"
# The authenticated-only path runs one targeted Creator check without creating
# signed-out visual evidence; the regular path also runs the signed-out check.
if [ "$PROFILE_ONLY" = YES ]; then
    python3 - "$EXPECTED_TESTS" "$AUTH_SUMMARY" "$AUTH_LOG" "$TEMP_ROOT/qa-credentials.json" "$TEMP_ROOT/qa-friend-credentials.json" "$QA_ACCOUNT" <<'PY'
import json
import re
import sys
from pathlib import Path

expected = int(sys.argv[1])
summaries = [json.load(open(sys.argv[2], encoding="utf-8"))]
passed = sum(summary.get("passedTests", 0) for summary in summaries)
failed = sum(summary.get("failedTests", 0) for summary in summaries)
skipped = sum(summary.get("skippedTests", 0) for summary in summaries)
qa_account = sys.argv[6]
print(f"Staging authenticated UI checks: {passed} passed, {skipped} skipped, {failed} failed.")
if skipped:
    credential_sets = [json.loads(Path(sys.argv[4]).read_text(encoding="utf-8"))]
    friend_credentials = Path(sys.argv[5])
    if friend_credentials.exists():
        credential_sets.append(json.loads(friend_credentials.read_text(encoding="utf-8")))
    log = Path(sys.argv[3]).read_text(encoding="utf-8", errors="replace")
    for credential_set in credential_sets:
        for value in credential_set.values():
            if isinstance(value, str) and value:
                log = log.replace(value, "[REDACTED]")
    skipped_lines = [line for line in log.splitlines()
                     if re.search(r"Test Case .* skipped|\btest skipped\s*[:-]|\bXCTSkip\b", line, re.I)]
    if skipped_lines:
        print("Skipped UI test reason(s):")
        print("\n".join(skipped_lines[-5:]))
if qa_account == "creator-friend-delivery" and passed == 0 and skipped == 1 and failed == 0:
    print("Accepted the recipient-setup preflight skip; no friend request or message was created.")
    raise SystemExit(0)
if passed != expected or skipped != 0 or failed != 0:
    raise SystemExit(f"Expected {expected} targeted Staging UI test(s) to pass without skips.")
PY
else
    python3 - "$EXPECTED_TESTS" "$SIGNED_OUT_SUMMARY" "$AUTH_SUMMARY" <<'PY'
import json
import sys

expected = int(sys.argv[1])
summaries = [json.load(open(path, encoding="utf-8")) for path in sys.argv[2:]]
passed = sum(summary.get("passedTests", 0) for summary in summaries)
failed = sum(summary.get("failedTests", 0) for summary in summaries)
skipped = sum(summary.get("skippedTests", 0) for summary in summaries)
print(f"Staging auth UI tests: {passed} passed, {skipped} skipped, {failed} failed.")
if passed != expected or skipped != 0 or failed != 0:
    raise SystemExit(f"Expected {expected} targeted Staging UI test(s) to pass without skips.")
PY
fi
