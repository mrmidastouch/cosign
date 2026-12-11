#!/bin/sh
set -eu

assert_release_feature_flags_disabled() {
    build_settings=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -target Cosign \
        -configuration Release \
        -sdk iphonesimulator \
        -showBuildSettings 2>/dev/null)

    settings=$(grep -Eo '<key>COSIGN_ENABLE_[A-Z0-9_]+_PREVIEW</key>' ios/Cosign/Info.plist \
        | sed -E 's#</?key>##g' | sort -u)
    if [ -z "$settings" ]; then
        printf 'No iOS feature flags were found in Info.plist.\n' >&2
        exit 1
    fi

    for setting in \
        $settings \
        COSIGN_ENABLE_ACCOUNT_LIFECYCLE \
        COSIGN_ENABLE_IOS_WORKSPACES \
        COSIGN_ENABLE_IOS_MARKETPLACE \
        COSIGN_ENABLE_IOS_BRAND_CREATOR_RANKING \
        COSIGN_ENABLE_IOS_DEAL_COMMUNICATION \
        COSIGN_ENABLE_IOS_DEAL_AGREEMENTS \
        COSIGN_ENABLE_IOS_DEAL_COMPLETION \
        COSIGN_ENABLE_IOS_CREATOR_COMMUNITY \
        COSIGN_ENABLE_IOS_DEAL_DELIVERABLES \
        COSIGN_ENABLE_IOS_IN_APP_NOTIFICATIONS \
        COSIGN_ENABLE_IOS_PUSH_REGISTRATION \
        COSIGN_ENABLE_IOS_PRODUCT_ANALYTICS \
        COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS \
        COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS \
        COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH \
        COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN; do
        actual_value=$(printf '%s\n' "$build_settings" \
            | awk -v name="$setting" '$1 == name && $2 == "=" { print $3 }' \
            | sort -u)
        if [ "$actual_value" != NO ]; then
            printf 'Release must keep %s disabled; got %s.\n' \
                "$setting" "${actual_value:-unset}" >&2
            exit 1
        fi
    done
    printf '%s\n' 'All iOS Release preview flags and app feature opt-ins resolve to NO.'
}

assert_release_feature_flags_disabled

assert_deal_communication_resolved_build_settings() {
    release_settings=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -target Cosign \
        -configuration Release \
        -sdk iphonesimulator \
        -showBuildSettings 2>/dev/null)
    release_value=$(printf '%s\n' "$release_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_COMMUNICATION" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$release_value" != NO ]; then
        printf 'Release deal communication must resolve to NO by default; got %s.\n' \
            "$release_value" >&2
        exit 1
    fi
    notification_default=$(printf '%s\n' "$release_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_IN_APP_NOTIFICATIONS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$notification_default" != NO ]; then
        printf 'Release in-app notifications must resolve to NO by default; got %s.\n' \
            "$notification_default" >&2
        exit 1
    fi
    agreements_default=$(printf '%s\n' "$release_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_AGREEMENTS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$agreements_default" != NO ]; then
        printf 'Release deal agreements must resolve to NO by default; got %s.\n' \
            "$agreements_default" >&2
        exit 1
    fi
    completion_default=$(printf '%s\n' "$release_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_COMPLETION" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$completion_default" != NO ]; then
        printf 'Release deal completion must resolve to NO by default; got %s.\n' \
            "$completion_default" >&2
        exit 1
    fi

    release_opt_in=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -target Cosign \
        -configuration Release \
        -sdk iphonesimulator \
        COSIGN_ENABLE_IOS_DEAL_COMMUNICATION=YES \
        COSIGN_ENABLE_IOS_BRAND_CREATOR_RANKING=YES \
        COSIGN_ENABLE_IOS_DEAL_AGREEMENTS=YES \
        COSIGN_ENABLE_IOS_DEAL_COMPLETION=YES \
        COSIGN_ENABLE_IOS_CREATOR_COMMUNITY=YES \
        COSIGN_ENABLE_IOS_DEAL_DELIVERABLES=YES \
        COSIGN_ENABLE_IOS_IN_APP_NOTIFICATIONS=YES \
        COSIGN_ENABLE_IOS_PUSH_REGISTRATION=YES \
        COSIGN_ENABLE_IOS_PRODUCT_ANALYTICS=YES \
        COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS=YES \
        COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS=YES \
        -showBuildSettings 2>/dev/null)
    release_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_COMMUNICATION" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$release_opt_in_value" != YES ]; then
        printf 'Release deal communication must preserve an explicit YES override; got %s.\n' \
            "$release_opt_in_value" >&2
        exit 1
    fi
    agreements_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_AGREEMENTS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$agreements_opt_in_value" != YES ]; then
        printf 'Release agreements must preserve an explicit YES override; got %s.\n' \
            "$agreements_opt_in_value" >&2
        exit 1
    fi
    completion_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_COMPLETION" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$completion_opt_in_value" != YES ]; then
        printf 'Release completion must preserve an explicit YES override; got %s.\n' \
            "$completion_opt_in_value" >&2
        exit 1
    fi
    community_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_CREATOR_COMMUNITY" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$community_opt_in_value" != YES ]; then
        printf 'Release Creator Community must preserve an explicit YES override; got %s.\n' \
            "$community_opt_in_value" >&2
        exit 1
    fi
    ranking_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_BRAND_CREATOR_RANKING" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$ranking_opt_in_value" != YES ]; then
        printf 'Release Brand Creator ranking must preserve an explicit YES override.\n' >&2
        exit 1
    fi
    deliverables_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_DELIVERABLES" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$deliverables_opt_in_value" != YES ]; then
        printf 'Release deliverables must preserve an explicit YES override; got %s.\n' \
            "$deliverables_opt_in_value" >&2
        exit 1
    fi
    notification_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_IN_APP_NOTIFICATIONS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$notification_opt_in_value" != YES ]; then
        printf 'Release in-app notifications must preserve an explicit YES override; got %s.\n' \
            "$notification_opt_in_value" >&2
        exit 1
    fi
    push_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_PUSH_REGISTRATION" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$push_opt_in_value" != YES ]; then
        printf 'Release push registration must preserve an explicit YES override; got %s.\n' \
            "$push_opt_in_value" >&2
        exit 1
    fi
    analytics_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_PRODUCT_ANALYTICS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$analytics_opt_in_value" != YES ]; then
        printf 'Release Product Analytics must preserve an explicit YES override; got %s.\n' \
            "$analytics_opt_in_value" >&2
        exit 1
    fi
    billing_records_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$billing_records_opt_in_value" != YES ]; then
        printf 'Release Brand Billing Records must preserve an explicit YES override; got %s.\n' \
            "$billing_records_opt_in_value" >&2
        exit 1
    fi
    payment_records_opt_in_value=$(printf '%s\n' "$release_opt_in" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$payment_records_opt_in_value" != YES ]; then
        printf 'Release Deal Payment Records must preserve an explicit YES override; got %s.\n' \
            "$payment_records_opt_in_value" >&2
        exit 1
    fi

    preview_settings=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -scheme 'Cosign QA' \
        -configuration Preview \
        -sdk iphonesimulator \
        -showBuildSettings 2>/dev/null)
    for setting in \
        COSIGN_ENABLE_DEAL_CHAT_PREVIEW \
        COSIGN_ENABLE_CREATOR_ROOM_PREVIEW \
        COSIGN_ENABLE_BRAND_INBOX_PREVIEW \
        COSIGN_ENABLE_CAMPAIGN_ROOM_PREVIEW \
        COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW \
        COSIGN_ENABLE_CREATOR_COMMUNITY_PREVIEW \
        COSIGN_ENABLE_CREATOR_CIRCLES_PREVIEW \
        COSIGN_CREATOR_CIRCLES_SCHEMA_READY \
        COSIGN_ENABLE_NOTIFICATIONS_PREVIEW \
        COSIGN_ENABLE_NOTIFICATION_PREFERENCES_PREVIEW; do
        value=$(printf '%s\n' "$preview_settings" \
            | awk -v name="$setting" '$1 == name && $2 == "=" { print $3 }' \
            | sort -u)
        if [ "$value" != YES ]; then
            printf 'Cosign QA Preview expected %s=YES; got %s.\n' \
                "$setting" "$value" >&2
            exit 1
        fi
    done

    preview_agreements_value=$(printf '%s\n' "$preview_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_AGREEMENTS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$preview_agreements_value" != NO ]; then
        printf 'The Staging Preview build should leave the Production-only agreements opt-in at NO; got %s.\n' \
            "$preview_agreements_value" >&2
        exit 1
    fi
    preview_completion_value=$(printf '%s\n' "$preview_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_COMPLETION" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$preview_completion_value" != NO ]; then
        printf 'The Staging Preview build should leave the Production-only completion opt-in at NO; got %s.\n' \
            "$preview_completion_value" >&2
        exit 1
    fi
    preview_community_value=$(printf '%s\n' "$preview_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_CREATOR_COMMUNITY" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$preview_community_value" != NO ]; then
        printf 'Cosign QA should leave the Production Community opt-in at NO; got %s.\n' \
            "$preview_community_value" >&2
        exit 1
    fi
    preview_push_value=$(printf '%s\n' "$preview_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_PUSH_REGISTRATION" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$preview_push_value" != NO ]; then
        printf 'Cosign QA must leave the Release push registration opt-in at NO; got %s.\n' \
            "$preview_push_value" >&2
        exit 1
    fi
    preview_analytics_value=$(printf '%s\n' "$preview_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_PRODUCT_ANALYTICS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$preview_analytics_value" != NO ]; then
        printf 'Cosign QA should leave the Production Product Analytics opt-in at NO; got %s.\n' \
            "$preview_analytics_value" >&2
        exit 1
    fi
    preview_billing_records_value=$(printf '%s\n' "$preview_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$preview_billing_records_value" != NO ]; then
        printf 'Cosign QA Preview must leave the Brand Billing Records opt-in at NO by default; got %s.\n' \
            "$preview_billing_records_value" >&2
        exit 1
    fi
    preview_payment_records_value=$(printf '%s\n' "$preview_settings" \
        | awk '$1 == "COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$preview_payment_records_value" != NO ]; then
        printf 'Cosign QA Preview must leave the Deal Payment Records opt-in at NO by default; got %s.\n' \
            "$preview_payment_records_value" >&2
        exit 1
    fi
    preview_dispute_value=$(printf '%s\n' "$preview_settings" \
        | awk '$1 == "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$preview_dispute_value" != NO ]; then
        printf 'Cosign QA Preview completion disputes should stay closed pending acceptance; got %s.\n' \
            "$preview_dispute_value" >&2
        exit 1
    fi

    printf '%s\n' 'Deal communication, agreements, and the in-app inbox resolve closed by default in Release; agreements preserve explicit Release opt-in and stay off as a Preview Release flag.'
    printf '%s\n' 'Product Analytics defaults off in Release, accepts an explicit Release opt-in, and leaves the Release switch off in Preview.'
    printf '%s\n' 'Brand Billing Records defaults off in Release and Preview and accepts an explicit Release opt-in.'
    printf '%s\n' 'Deal Payment Records defaults off in Release and Preview and accepts an explicit Release opt-in.'
}

assert_deal_communication_resolved_build_settings

assert_production_email_auth_defaults_disabled() {
    for setting in COSIGN_ENABLE_EMAIL_SIGNUP COSIGN_ENABLE_EMAIL_RECOVERY; do
        project_value=$(awk -v name="$setting" '$1 == name ":" && $2 == "NO" { print $2 }' ios/project.yml | sort -u)
        release_value=$(awk -v name="$setting" '$1 == name && $2 == "=" { print $3 }' ios/Cosign/Config/Release.xcconfig | sort -u)
        if [ "$project_value" != NO ] || [ "$release_value" != NO ]; then
            printf 'iOS production must default %s off in XcodeGen and Release.xcconfig.\n' "$setting" >&2
            exit 1
        fi
    done
    printf '%s\n' 'Production signup and recovery remain disabled until their auth flows are verified.'
}

assert_production_email_auth_defaults_disabled

assert_account_entry_and_no_product_tour() {
    if ! grep -Fq 'AccountEntryGateView()' ios/Cosign/Sources/CosignApp.swift \
        || grep -Fq 'FoundationView()' ios/Cosign/Sources/CosignApp.swift; then
        printf 'The app must open the real account entry flow without a static holding screen.\n' >&2
        exit 1
    fi
    if grep -R -n -E 'CosignProductPreviewView|COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW|startInProductPreview' \
        ios/Cosign/Sources ios/Cosign.xcodeproj ios/project.yml; then
        printf 'The accountless product tour must be removed from the iOS app.\n' >&2
        exit 1
    fi
    printf '%s\n' 'The iOS app opens account entry and contains no accountless product tour.'
}

assert_account_entry_and_no_product_tour

assert_apple_sign_in_entitlement() {
    python3 - <<'PY'
import plistlib
from pathlib import Path

entitlements = plistlib.loads(Path("ios/Cosign/Cosign.entitlements").read_bytes())
assert entitlements.get("com.apple.developer.applesignin") == ["Default"], \
    "The app must carry the registered Sign in with Apple entitlement."
project = Path("ios/Cosign.xcodeproj/project.pbxproj").read_text()
assert 'com.apple.SignInWithApple' in project, \
    "The Xcode target must advertise the enabled Apple sign-in capability."
PY
}

assert_apple_sign_in_entitlement

assert_email_auth_gates() {
    scheme_name="$1"
    configuration_name="$2"
    expected_auth="$3"
    expected_signup="$4"
    expected_recovery="$5"

    build_settings=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -target Cosign \
        -configuration "$configuration_name" \
        -sdk iphonesimulator \
        -showBuildSettings 2>/dev/null)
    actual_value=$(printf '%s\n' "$build_settings" \
        | awk '$1 == "COSIGN_ENABLE_EMAIL_AUTH_PREVIEW" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$actual_value" != "$expected_auth" ]; then
        printf '%s (%s) expected email auth=%s.\n' \
            "$scheme_name" "$configuration_name" "$expected_auth" >&2
        exit 1
    fi

    for entry in \
        "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW=$expected_signup" \
        "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW=$expected_recovery"; do
        setting=${entry%%=*}
        expected=${entry#*=}
        actual_value=$(printf '%s\n' "$build_settings" \
            | awk -v name="$setting" '$1 == name && $2 == "=" { print $3 }' \
            | sort -u)
        if [ "$actual_value" != "$expected" ]; then
            printf '%s (%s) expected %s=%s; got %s.\n' \
                "$scheme_name" "$configuration_name" "$setting" "$expected" "${actual_value:-unset}" >&2
            exit 1
        fi
    done
}

assert_email_auth_gates Cosign Release NO NO NO
assert_email_auth_gates 'Cosign QA' Preview YES YES YES

for setting in COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW; do
    project_value=$(awk -v name="$setting" '
        /^        Preview:$/ { in_preview = 1; next }
        /^        Release:$/ || /^      base:$/ { in_preview = 0 }
        in_preview && $1 == name ":" { print $2 }
    ' ios/project.yml | sort -u)
    if [ "$project_value" != YES ]; then
        printf 'XcodeGen Staging Preview must keep %s enabled for controlled email acceptance.\n' "$setting" >&2
        exit 1
    fi
done

assert_social_auth_gates() {
    scheme_name="$1"
    configuration_name="$2"
    build_settings=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -scheme "$scheme_name" \
        -configuration "$configuration_name" \
        -sdk iphonesimulator \
        -showBuildSettings 2>/dev/null)

    for setting in \
        COSIGN_ENABLE_APPLE_AUTH_PREVIEW COSIGN_ENABLE_APPLE_AUTH \
        COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW COSIGN_ENABLE_GOOGLE_AUTH; do
        expected_value=NO
        if [ "$scheme_name" = 'Cosign QA' ] \
            && [ "$configuration_name" = Preview ] \
            && { [ "$setting" = COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW ] \
                || [ "$setting" = COSIGN_ENABLE_APPLE_AUTH_PREVIEW ]; }; then
            expected_value=YES
        fi
        actual_value=$(printf '%s\n' "$build_settings" \
            | awk -v name="$setting" '$1 == name && $2 == "=" { print $3 }' \
            | sort -u)
        if [ "$actual_value" != "$expected_value" ]; then
            printf '%s (%s) expected %s=%s.\n' \
                "$scheme_name" "$configuration_name" "$setting" "$expected_value" >&2
            exit 1
        fi
    done
}

assert_social_auth_gates Cosign Release
assert_social_auth_gates 'Cosign QA' Preview

assert_staff_workspace_switch_disabled() {
    scheme_name="$1"
    configuration_name="$2"
    build_settings=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -scheme "$scheme_name" \
        -configuration "$configuration_name" \
        -showBuildSettings 2>/dev/null)
    actual_value=$(printf '%s\n' "$build_settings" \
        | awk '$1 == "COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH" && $2 == "=" { print $3 }' \
        | sort -u)
    if [ "$actual_value" != NO ]; then
        printf '%s (%s) must keep the Staff section switch disabled until hosted migration verification.\n' \
            "$scheme_name" "$configuration_name" >&2
        exit 1
    fi
}

assert_staff_workspace_switch_disabled Cosign Release
assert_staff_workspace_switch_disabled 'Cosign QA' Preview

assert_backend_config() {
    scheme_name="$1"
    configuration_name="$2"
    configured_environment="$3"
    empty_environment="$4"

    build_settings=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -target Cosign \
        -configuration "$configuration_name" \
        -sdk iphonesimulator \
        -showBuildSettings 2>/dev/null)
    backend_environment=$(printf '%s\n' "$build_settings" \
        | awk '$1 == "COSIGN_BACKEND_ENVIRONMENT" && $2 == "=" { print $3 }' \
        | sort -u)
    backend_url=$(printf '%s\n' "$build_settings" \
        | awk '$1 == "COSIGN_SUPABASE_URL" && $2 == "=" { print $3 }' \
        | sort -u)
    publishable_key=$(printf '%s\n' "$build_settings" \
        | awk '$1 == "COSIGN_SUPABASE_PUBLISHABLE_KEY" && $2 == "=" { print $3 }' \
        | sort -u)

    if [ -z "$backend_url" ] && [ -z "$publishable_key" ] \
        && [ "$backend_environment" = "$empty_environment" ]; then
        return
    fi

    case "$publishable_key" in
        sb_publishable_*) ;;
        *) printf '%s (%s) must use an empty backend or a publishable key.\n' \
            "$scheme_name" "$configuration_name" >&2; exit 1 ;;
    esac
    case "$configured_environment" in
        production)
            if [ "$backend_environment" != production ] \
                || { [ "$backend_url" != "https://hecmarjdbxnconcipnxp.supabase.co" ] \
                    && [ "$backend_url" != "https://auth.join-cosign.com" ]; }; then
                printf '%s (%s) backend does not match an approved Cosign Production endpoint.\n' \
                    "$scheme_name" "$configuration_name" >&2
                exit 1
            fi
            ;;
        staging)
            if [ "$backend_environment" != staging ] \
                || { [ "$backend_url" != "https://uezrfdruqotvwzlzglqi.supabase.co" ] \
                    && [ "$backend_url" != "https://auth-staging.join-cosign.com" ]; }; then
                printf '%s (%s) backend does not match an approved Cosign Staging endpoint.\n' \
                    "$scheme_name" "$configuration_name" >&2
                exit 1
            fi
            ;;
        *)
            printf '%s (%s) has unsupported configured environment %s.\n' \
                "$scheme_name" "$configuration_name" "$configured_environment" >&2
            exit 1
            ;;
    esac
}

assert_backend_config Cosign Release production production
assert_backend_config 'Cosign QA' Preview staging development

assert_workspace_release_gate_and_role_routes() {
    temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-workspace-release-policy.XXXXXX")
    trap 'rm -rf "$temp_dir"' EXIT HUP INT TERM

    cat > "$temp_dir/main.swift" <<'SWIFT'
import Foundation

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    guard value() else { fatalError(message) }
}

func releaseInfo(_ url: String, workspaces: String = "YES") -> [String: Any] {
    [
        "COSIGN_BACKEND_ENVIRONMENT": "production",
        "COSIGN_ENABLE_IOS_WORKSPACES": workspaces,
        "COSIGN_ENABLE_CREATOR_DESK_PREVIEW": "NO",
        "COSIGN_ENABLE_BRAND_DESK_PREVIEW": "NO",
        "COSIGN_SUPABASE_URL": url,
    ]
}

for url in [
    "https://hecmarjdbxnconcipnxp.supabase.co",
    "https://auth.join-cosign.com",
] {
    let enabled = NativeWorkspaceAvailability.productionEnabled(
        info: releaseInfo(url), backendConfigured: true
    )
    require(enabled, "The explicit Release opt-in must accept the exact Production host: \(url)")
    require(
        NativeWorkspaceAvailability.deskEnabled(
            previewFlag: "COSIGN_ENABLE_CREATOR_DESK_PREVIEW",
            info: releaseInfo(url), backendConfigured: true
        ),
        "The Creator Desk must follow the shared Release opt-in."
    )
    require(
        NativeWorkspaceAvailability.deskEnabled(
            previewFlag: "COSIGN_ENABLE_BRAND_DESK_PREVIEW",
            info: releaseInfo(url), backendConfigured: true
        ),
        "The Brand Desk must follow the shared Release opt-in."
    )
}

let productionURL = "https://hecmarjdbxnconcipnxp.supabase.co"
require(
    !NativeWorkspaceAvailability.productionEnabled(
        info: releaseInfo(productionURL, workspaces: "NO"), backendConfigured: true
    ),
    "A configured Production backend must not open Release account/Desk routes by itself."
)
for url in [
    "https://uezrfdruqotvwzlzglqi.supabase.co",
    "https://auth-staging.join-cosign.com",
    "https://auth.join-cosign.com.evil.example",
    "http://auth.join-cosign.com",
    "https://auth.join-cosign.com:443",
    "https://auth.join-cosign.com/path",
    "https://auth.join-cosign.com/?next=/",
    "https://user@auth.join-cosign.com",
    "https://auth.join-cosign.com#fragment",
] {
    require(
        !NativeWorkspaceAvailability.productionEnabled(
            info: releaseInfo(url), backendConfigured: true
        ),
        "Release must reject a non-allowlisted or non-canonical Production URL: \(url)"
    )
}
require(
    !NativeWorkspaceAvailability.productionEnabled(
        info: releaseInfo(productionURL), backendConfigured: false
    ),
    "A valid endpoint without configured backend credentials must remain closed."
)
require(
    !NativeWorkspaceAvailability.productionEnabled(
        info: [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_ENABLE_IOS_WORKSPACES": true,
            "COSIGN_SUPABASE_URL": productionURL,
        ], backendConfigured: true
    ),
    "The Release gate must require the explicit YES build setting, not a truthy non-string value."
)
require(
    NativeWorkspaceAvailability.deskEnabled(
        previewFlag: "COSIGN_ENABLE_CREATOR_DESK_PREVIEW",
        info: [
            "COSIGN_BACKEND_ENVIRONMENT": "staging",
            "COSIGN_ENABLE_CREATOR_DESK_PREVIEW": "YES",
        ], backendConfigured: false
    ),
    "Staging Preview must keep its own preview-flag path without requiring Release opt-in."
)
require(
    !NativeWorkspaceAvailability.deskEnabled(
        previewFlag: "COSIGN_ENABLE_CREATOR_DESK_PREVIEW",
        info: [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_ENABLE_IOS_WORKSPACES": "NO",
            "COSIGN_ENABLE_CREATOR_DESK_PREVIEW": "YES",
            "COSIGN_SUPABASE_URL": productionURL,
        ], backendConfigured: true
    ),
    "A Preview flag must not bypass the Release workspace opt-in."
)
print("Release workspace allowlist, default-off gate, role Desk gates, and Staging Preview bypass passed.")
SWIFT

    swiftc ios/Cosign/Sources/SupabaseBackendHostPolicy.swift \
        "$temp_dir/main.swift" -o "$temp_dir/workspace-policy-tests"
    "$temp_dir/workspace-policy-tests"

    python3 - <<'PY'
from pathlib import Path

onboarding = Path("ios/Cosign/Sources/OnboardingStartView.swift").read_text()
router = Path("ios/Cosign/Sources/RoleDeskViews.swift").read_text()
progression = Path("ios/Cosign/Sources/CreatorProgressionService.swift").read_text()
release = Path("ios/Cosign/Config/Release.xcconfig").read_text()
project = Path("ios/project.yml").read_text()
release_target_config = project.split("        Release:\n", 1)[1].split("      base:", 1)[0]

for expected in (
    "case .creatorSetupDesk(let name, let handle, let draft):",
    "case .brandDesk(let workspaceID):",
    "role: .brand,",
    "case .saved(let role, .complete):",
    "role: role,",
    "stage = .saved(.creator, .complete)",
    "stage = .brandDesk(workspaceID: workspaceID)",
):
    assert expected in onboarding, f"Missing role-matched onboarding completion route: {expected}"

selected_entry = router.split("struct SelectedRoleDeskEntryView: View", 1)[1]
creator_load = selected_entry.split("if role == .creator {", 1)[1].split("} else {", 1)[0]
brand_load = selected_entry.split("} else {\n                switch try await OnboardingResumeService.brand()", 1)[1].split("\n            }\n        } catch", 1)[0]
assert "case .draft" in creator_load and "route = .creatorSetup" in creator_load
assert "case .ready:" in creator_load and "route = deskEnabled ? .creator : .unavailable" in creator_load
assert "case .identityRequired: route = .onboarding" in creator_load
assert "case .ready(let workspaceID, let profileID, let brandName):" in brand_load
assert "route = deskEnabled\n                        ? .brand(workspaceID: workspaceID, profileID: profileID, name: brandName)\n                        : .unavailable" in brand_load
assert "case .chooseWorkspace(let workspaces):" in brand_load
assert "case .identityRequired, .draft: route = .onboarding" in brand_load
assert "let key = role == .creator" in selected_entry
assert '"COSIGN_ENABLE_CREATOR_DESK_PREVIEW"' in selected_entry
assert '"COSIGN_ENABLE_BRAND_DESK_PREVIEW"' in selected_entry
assert "case .saved(let role, .complete):" in onboarding and "role: role," in onboarding

assert 'COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN: NO' in release_target_config, \
    "XcodeGen Release must override the base login check-in setting to NO."
assert "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN = YES" not in release
assert '"COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN") as? String == "YES"' in progression, \
    "Creator login check-in must remain controlled by its explicit build flag."
PY
    printf '%s\n' 'Onboarding completion and resume keep Creator/Brand routes matched; Release login check-in stays disabled.'
}

assert_workspace_release_gate_and_role_routes

assert_marketplace_release_gate_and_preview_mapping() {
    temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-marketplace-release-policy.XXXXXX")
    trap 'rm -rf "$temp_dir"' EXIT HUP INT TERM

    cat > "$temp_dir/main.swift" <<'SWIFT'
import Foundation

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    guard value() else { fatalError(message) }
}

let surfaces = NativeCampaignMarketplace.Surface.allCases
let allowedProductionURLs = [
    "https://hecmarjdbxnconcipnxp.supabase.co",
    "https://auth.join-cosign.com",
]

func releaseInfo(
    _ url: String,
    workspaces: Any = "YES",
    marketplace: Any = "YES"
) -> [String: Any] {
    [
        "COSIGN_BACKEND_ENVIRONMENT": "production",
        "COSIGN_ENABLE_IOS_WORKSPACES": workspaces,
        "COSIGN_ENABLE_IOS_MARKETPLACE": marketplace,
        "COSIGN_SUPABASE_URL": url,
    ]
}

for url in allowedProductionURLs {
    for surface in surfaces {
        require(
            NativeCampaignMarketplace.isEnabled(
                surface, info: releaseInfo(url), backendConfigured: true
            ),
            "An explicit Marketplace opt-in plus the validated Production workspace gate should enable \(surface) at \(url)."
        )
    }
}

for surface in surfaces {
    require(
        !NativeCampaignMarketplace.isEnabled(
            surface,
            info: releaseInfo(allowedProductionURLs[0], marketplace: "NO"),
            backendConfigured: true
        ),
        "Production marketplace surface \(surface) must stay off when its explicit flag is NO."
    )
    require(
        !NativeCampaignMarketplace.isEnabled(
            surface,
            info: releaseInfo(allowedProductionURLs[0], workspaces: "NO"),
            backendConfigured: true
        ),
        "Marketplace opt-in must not bypass the validated Production workspace gate for \(surface)."
    )
    require(
        !NativeCampaignMarketplace.isEnabled(
            surface, info: releaseInfo(allowedProductionURLs[0]), backendConfigured: false
        ),
        "Marketplace surface \(surface) must stay off when Production backend configuration is incomplete."
    )
    require(
        !NativeCampaignMarketplace.isEnabled(
            surface,
            info: releaseInfo("https://auth.join-cosign.com.attacker.example"),
            backendConfigured: true
        ),
        "Marketplace must reject a lookalike Production host for \(surface)."
    )
    require(
        !NativeCampaignMarketplace.isEnabled(
            surface,
            info: releaseInfo(allowedProductionURLs[0], marketplace: true),
            backendConfigured: true
        ),
        "Production Marketplace opt-in must be the exact YES string for \(surface)."
    )
}

require(
    !NativeCampaignMarketplace.isEnabled(
        .publicCampaignLink,
        info: [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_ENABLE_IOS_WORKSPACES": "YES",
            "COSIGN_ENABLE_IOS_MARKETPLACE": "NO",
            "COSIGN_SUPABASE_URL": allowedProductionURLs[0],
            "COSIGN_ENABLE_BOARD_PREVIEW": "YES",
        ], backendConfigured: true
    ),
    "Preview flags must not open a direct public campaign link in Production."
)

let expectedPreviewMapping: [(NativeCampaignMarketplace.Surface, [String])] = [
    (.creatorBoard, ["COSIGN_ENABLE_BOARD_PREVIEW"]),
    (.brandCampaigns, ["COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW"]),
    (.brandCreators, ["COSIGN_ENABLE_BRAND_CREATORS_PREVIEW"]),
    (.publicBrandCampaigns, ["COSIGN_ENABLE_PUBLIC_BRAND_CAMPAIGNS_PREVIEW", "COSIGN_ENABLE_BOARD_PREVIEW"]),
    (.publicCampaignLink, []),
    (.creatorDeals, ["COSIGN_ENABLE_CREATOR_DEALS_PREVIEW"]),
    (.creatorDealBrief, ["COSIGN_ENABLE_CREATOR_DEALS_PREVIEW", "COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW"]),
]
let everyPreviewFlag = Set(expectedPreviewMapping.flatMap { $0.1 })
for (surface, expectedFlags) in expectedPreviewMapping {
    require(surface.previewFlags == expectedFlags, "Unexpected Preview flag mapping for \(surface).")
    var previewInfo: [String: Any] = [
        "COSIGN_BACKEND_ENVIRONMENT": "staging",
        "COSIGN_ENABLE_IOS_MARKETPLACE": "NO",
    ]
    for flag in everyPreviewFlag { previewInfo[flag] = "NO" }
    for flag in expectedFlags { previewInfo[flag] = "YES" }
    require(
        NativeCampaignMarketplace.isEnabled(surface, info: previewInfo, backendConfigured: false),
        "The mapped Preview flags should enable \(surface) without a Release setting or backend client."
    )
    for requiredFlag in expectedFlags {
        var missingFlagInfo = previewInfo
        missingFlagInfo[requiredFlag] = "NO"
        require(
            !NativeCampaignMarketplace.isEnabled(surface, info: missingFlagInfo, backendConfigured: false),
            "Missing Preview flag \(requiredFlag) must keep \(surface) closed."
        )
    }
}

let ranking = NativeBrandCreatorRanking.releaseFlag
let previewRanking = "COSIGN_ENABLE_BRAND_CREATOR_BRIEF_RANKING_PREVIEW"
var rankingInfo = releaseInfo(allowedProductionURLs[0])
rankingInfo[previewRanking] = "YES"
require(!NativeBrandCreatorRanking.isEnabled(info: rankingInfo, backendConfigured: true),
        "Release ranking must not start from a Preview flag.")
rankingInfo[ranking] = "YES"
require(NativeBrandCreatorRanking.isEnabled(info: rankingInfo, backendConfigured: true),
        "A configured Release marketplace must honor an explicit ranking opt-in.")
require(!NativeBrandCreatorRanking.isEnabled(info: rankingInfo, backendConfigured: false),
        "Release ranking must require the configured Production backend.")
rankingInfo[NativeCampaignMarketplace.releaseFlag] = "NO"
require(!NativeBrandCreatorRanking.isEnabled(info: rankingInfo, backendConfigured: true),
        "A ranking opt-in must not enable the marketplace itself.")
rankingInfo["COSIGN_BACKEND_ENVIRONMENT"] = "staging"
rankingInfo[previewRanking] = "NO"
require(!NativeBrandCreatorRanking.isEnabled(info: rankingInfo, backendConfigured: false),
        "Release ranking must not enable Staging ranking.")
rankingInfo[previewRanking] = "YES"
require(NativeBrandCreatorRanking.isEnabled(info: rankingInfo, backendConfigured: false),
        "The independent Preview ranking option must remain available for acceptance.")

print("Marketplace Release opt-in, validated hosts, Preview mapping, public links, and independent Brand Creator ranking passed.")
SWIFT

    swiftc ios/Cosign/Sources/SupabaseBackendHostPolicy.swift \
        "$temp_dir/main.swift" -o "$temp_dir/marketplace-policy-tests"
    "$temp_dir/marketplace-policy-tests"

    preview_settings=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -scheme 'Cosign QA' \
        -configuration Preview \
        -sdk iphonesimulator \
        -showBuildSettings 2>/dev/null)
    for setting in \
        COSIGN_ENABLE_BOARD_PREVIEW \
        COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW \
        COSIGN_ENABLE_BRAND_CREATORS_PREVIEW \
        COSIGN_ENABLE_PUBLIC_BRAND_CAMPAIGNS_PREVIEW \
        COSIGN_ENABLE_CREATOR_DEALS_PREVIEW \
        COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW; do
        actual_value=$(printf '%s\n' "$preview_settings" \
            | awk -v name="$setting" '$1 == name && $2 == "=" { print $3 }' \
            | sort -u)
        if [ "$actual_value" != YES ]; then
            printf 'Cosign QA Preview expected %s=YES; got %s.\n' \
                "$setting" "${actual_value:-unset}" >&2
            exit 1
        fi
    done

    python3 - <<'PY'
from pathlib import Path
release = Path("ios/Cosign/Config/Release.xcconfig").read_text()
project = Path("ios/project.yml").read_text()
assert "COSIGN_ENABLE_IOS_MARKETPLACE = NO" in release
assert "COSIGN_ENABLE_IOS_MARKETPLACE: NO" in project
PY
    printf '%s\n' 'Cosign QA Preview resolves every required marketplace preview switch to YES; Release marketplace defaults remain NO.'
}

assert_marketplace_release_gate_and_preview_mapping

assert_deal_agreements_release_policy() {
    temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-agreements-release-policy.XXXXXX")
    trap 'rm -rf "$temp_dir"' EXIT HUP INT TERM

    cat > "$temp_dir/main.swift" <<'SWIFT'
import Foundation

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    guard value() else { fatalError(message) }
}

let productionURLs = [
    "https://hecmarjdbxnconcipnxp.supabase.co",
    "https://auth.join-cosign.com",
]

func releaseInfo(
    _ url: String,
    agreement: Any = "YES",
    marketplace: Any = "YES",
    workspaces: Any = "YES"
) -> [String: Any] {
    [
        "COSIGN_BACKEND_ENVIRONMENT": "production",
        NativeDealAgreements.releaseFlag: agreement,
        NativeCampaignMarketplace.releaseFlag: marketplace,
        NativeWorkspaceAvailability.releaseFlag: workspaces,
        "COSIGN_SUPABASE_URL": url,
    ]
}

require(NativeDealAgreements.releaseFlag == "COSIGN_ENABLE_IOS_DEAL_AGREEMENTS",
        "Use the dedicated agreements Release opt-in.")
for url in productionURLs {
    require(NativeDealAgreements.isEnabled(
        info: releaseInfo(url), backendConfigured: true
    ), "Explicit agreement opt-in with the validated Production gates should enable at \(url).")
}
require(!NativeDealAgreements.isEnabled(
    info: releaseInfo(productionURLs[0], agreement: "NO"), backendConfigured: true
), "Agreements should remain closed at the default NO setting.")
require(!NativeDealAgreements.isEnabled(
    info: releaseInfo(productionURLs[0], agreement: true), backendConfigured: true
), "Release opt-in must be the exact YES string.")
require(!NativeDealAgreements.isEnabled(
    info: releaseInfo(productionURLs[0], workspaces: "NO"), backendConfigured: true
), "Agreements must not bypass the Production workspace gate.")
require(!NativeDealAgreements.isEnabled(
    info: releaseInfo(productionURLs[0], marketplace: "NO"), backendConfigured: true
), "Agreements must not bypass the Production marketplace gate.")
require(!NativeDealAgreements.isEnabled(
    info: releaseInfo(productionURLs[0], agreement: "YES"), backendConfigured: false
), "Agreements must remain closed without a configured Production backend.")
require(!NativeDealAgreements.isEnabled(
    info: releaseInfo("https://auth.join-cosign.com.attacker.example"), backendConfigured: true
), "Agreements must reject a lookalike Production host.")

for environment in ["development", "staging"] {
    require(!NativeDealAgreements.isEnabled(
        info: [
            "COSIGN_BACKEND_ENVIRONMENT": environment,
            NativeDealAgreements.releaseFlag: "YES",
            NativeCampaignMarketplace.releaseFlag: "YES",
            NativeWorkspaceAvailability.releaseFlag: "YES",
            "COSIGN_SUPABASE_URL": productionURLs[0],
        ], backendConfigured: true
    ), "The Production agreements flag must not turn on in \(environment) Preview.")
}

print("Deal agreements require their exact Release opt-in, validated Production host, workspace and marketplace gates, and configured backend.")
SWIFT

    swiftc ios/Cosign/Sources/SupabaseBackendHostPolicy.swift \
        "$temp_dir/main.swift" -o "$temp_dir/deal-agreement-policy-tests"
    "$temp_dir/deal-agreement-policy-tests"

    python3 - <<'PY'
from pathlib import Path

creator = Path("ios/Cosign/Sources/CreatorDealWorkspaceView.swift").read_text()
brand = Path("ios/Cosign/Sources/BrandContractsView.swift").read_text()
creator_body = creator[creator.index("var body: some View"):creator.index("@ViewBuilder private func dealWorkflow(")]
assert 'if CosignBackend.isProduction {\n                                if CosignBackend.dealAgreementsEnabled {' in creator_body
assert "agreementSection(workspace, proxy: proxy, actorID: actorID)" in creator_body
assert "dealWorkflow(workspace, proxy: proxy, actorID: actorID)" in creator_body
assert "private var agreementToolsReady: Bool {\n        !CosignBackend.isProduction || CosignBackend.dealAgreementsEnabled" in brand
PY
    printf '%s\n' 'The agreement-specific feature gate preserves existing Staging Preview routes and does not mount Production payment or review controls.'
}

assert_deal_agreements_release_policy

assert_deal_completion_release_policy() {
    temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-completion-release-policy.XXXXXX")
    trap 'rm -rf "$temp_dir"' EXIT HUP INT TERM

    cat > "$temp_dir/main.swift" <<'SWIFT'
import Foundation

func require(_ value: @autoclosure () -> Bool, _ message: String) {
    guard value() else { fatalError(message) }
}

let productionURLs = [
    "https://hecmarjdbxnconcipnxp.supabase.co",
    "https://auth.join-cosign.com",
]

func releaseInfo(
    _ url: String,
    completion: Any = "YES",
    marketplace: Any = "YES",
    workspaces: Any = "YES"
) -> [String: Any] {
    [
        "COSIGN_BACKEND_ENVIRONMENT": "production",
        NativeDealCompletion.releaseFlag: completion,
        NativeCampaignMarketplace.releaseFlag: marketplace,
        NativeWorkspaceAvailability.releaseFlag: workspaces,
        "COSIGN_SUPABASE_URL": url,
    ]
}

require(NativeDealCompletion.releaseFlag == "COSIGN_ENABLE_IOS_DEAL_COMPLETION",
        "Use the dedicated completion Release opt-in.")
for url in productionURLs {
    require(NativeDealCompletion.isEnabled(
        info: releaseInfo(url), backendConfigured: true
    ), "Explicit completion opt-in with the validated Production gates should enable at \(url).")
}
require(!NativeDealCompletion.isEnabled(
    info: releaseInfo(productionURLs[0], completion: "NO"), backendConfigured: true
), "Completion should remain closed at the default NO setting.")
require(!NativeDealCompletion.isEnabled(
    info: releaseInfo(productionURLs[0], completion: true), backendConfigured: true
), "Release opt-in must be the exact YES string.")
require(!NativeDealCompletion.isEnabled(
    info: releaseInfo(productionURLs[0], workspaces: "NO"), backendConfigured: true
), "Completion must not bypass the Production workspace gate.")
require(!NativeDealCompletion.isEnabled(
    info: releaseInfo(productionURLs[0], marketplace: "NO"), backendConfigured: true
), "Completion must not bypass the Production marketplace gate.")
require(!NativeDealCompletion.isEnabled(
    info: releaseInfo(productionURLs[0]), backendConfigured: false
), "Completion must remain closed without a configured Production backend.")
require(!NativeDealCompletion.isEnabled(
    info: releaseInfo("https://auth.join-cosign.com.attacker.example"), backendConfigured: true
), "Completion must reject a lookalike Production host.")

for environment in ["development", "staging"] {
    require(!NativeDealCompletion.isEnabled(
        info: [
            "COSIGN_BACKEND_ENVIRONMENT": environment,
            NativeDealCompletion.releaseFlag: "YES",
            NativeCampaignMarketplace.releaseFlag: "YES",
            NativeWorkspaceAvailability.releaseFlag: "YES",
            "COSIGN_SUPABASE_URL": productionURLs[0],
        ], backendConfigured: true
    ), "The Production completion flag must not turn on in \(environment) Preview.")
}

print("Deal completion requires its exact Release opt-in, validated Production host, workspace and marketplace gates, and configured backend.")
SWIFT

    swiftc ios/Cosign/Sources/SupabaseBackendHostPolicy.swift \
        "$temp_dir/main.swift" -o "$temp_dir/deal-completion-policy-tests"
    "$temp_dir/deal-completion-policy-tests"

    python3 - <<'PY'
from pathlib import Path
service = Path("ios/Cosign/Sources/DealCompletionDisputesService.swift").read_text()
availability = service[service.index("enum DealCompletionDisputeAvailability {"):service.index("struct DealCompletionDisputeFileAttempt")]
assert '"COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW") as? String == "YES"' in availability
assert "!CosignBackend.isProduction" in availability
assert "CosignBackend.isProduction ? CosignBackend.dealCompletionEnabled : previewReady" in availability
assert "CosignBackend.staffWorkspaceSwitchEnabled && CosignBackend.dealCompletionEnabled" in availability
staff = Path("ios/Cosign/Sources/StaffWorkspaceSwitchView.swift").read_text()
assert "if DealCompletionDisputeAvailability.previewReady {" in staff
assert "if DealCompletionDisputeAvailability.staffReleaseReady {" in staff
assert "DealCompletionDisputeAvailability.participantReady" not in staff
staff_view = Path("ios/Cosign/Sources/StaffDealCompletionDisputesView.swift").read_text()
assert "guard DealCompletionDisputeAvailability.staffReady else" in staff_view
PY
    printf '%s\n' 'Completion participant access requires its feature flag. Release dispute review also requires the Staff workspace setting.'
}

assert_deal_completion_release_policy

printf '%s\n' 'Release auth remains fail-closed; Cosign QA Preview enables Staging sign-in, signup, recovery, and configured social auth.'
