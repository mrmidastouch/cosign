#!/bin/sh
set -eu

assert_preview_config() {
    scheme_name="$1"
    configuration_name="$2"
    expected_value="$3"

    build_settings=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -scheme "$scheme_name" \
        -configuration "$configuration_name" \
        -showBuildSettings 2>/dev/null)
    actual_value=$(printf '%s\n' "$build_settings" \
        | awk '$1 == "COSIGN_ENABLE_ACCOUNTLESS_DEMO_PREVIEW" && $2 == "=" { print $3 }' \
        | sort -u)

    if [ "$actual_value" != "$expected_value" ]; then
        printf '%s (%s) expected accountless preview %s, got %s\n' \
            "$scheme_name" "$configuration_name" "$expected_value" "${actual_value:-unset}" >&2
        exit 1
    fi
}

assert_preview_config Cosign Release NO
assert_preview_config 'Cosign Demo' Preview YES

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
        printf 'No iOS preview flags were found in Info.plist.\n' >&2
        exit 1
    fi

    for setting in $settings; do
        actual_value=$(printf '%s\n' "$build_settings" \
            | awk -v name="$setting" '$1 == name && $2 == "=" { print $3 }' \
            | sort -u)
        if [ "$actual_value" != NO ]; then
            printf 'Release must keep %s disabled; got %s.\n' \
                "$setting" "${actual_value:-unset}" >&2
            exit 1
        fi
    done
    printf '%s\n' 'All iOS Release preview flags resolve to NO.'
}

assert_release_feature_flags_disabled

assert_production_email_auth_defaults_disabled() {
    for setting in COSIGN_ENABLE_EMAIL_SIGNUP COSIGN_ENABLE_EMAIL_RECOVERY; do
        project_value=$(awk -v name="$setting" '$1 == name ":" && $2 == "NO" { print $2 }' ios/project.yml | sort -u)
        release_value=$(awk -v name="$setting" '$1 == name && $2 == "=" { print $3 }' ios/Cosign/Config/Release.xcconfig | sort -u)
        if [ "$project_value" != NO ] || [ "$release_value" != NO ]; then
            printf 'iOS production must default %s off in XcodeGen and Release.xcconfig.\n' "$setting" >&2
            exit 1
        fi
    done
    printf '%s\n' 'Production signup and password recovery default to off until Auth callbacks and templates are verified.'
}

assert_production_email_auth_defaults_disabled

if ! grep -Fq 'if NativeEmailAuthConfiguration.accountEntryEnabled {' ios/Cosign/Sources/CosignApp.swift \
    || ! grep -Fq 'authPreviewEnabled || CosignBackend.productionAuthAvailable' ios/Cosign/Sources/CosignBackend.swift; then
    printf 'iOS account entry must accept the QA preview or a validated production backend.\n' >&2
    exit 1
fi
printf '%s\n' 'iOS account entry opens for Preview QA or a validated production backend.'

assert_email_auth_gates() {
    scheme_name="$1"
    configuration_name="$2"
    expected_auth="$3"

    build_settings=$(xcodebuild \
        -project ios/Cosign.xcodeproj \
        -target Cosign \
        -configuration "$configuration_name" \
        -sdk iphonesimulator \
        -showBuildSettings 2>/dev/null)
    for setting in COSIGN_ENABLE_EMAIL_AUTH_PREVIEW; do
        actual_value=$(printf '%s\n' "$build_settings" \
            | awk -v name="$setting" '$1 == name && $2 == "=" { print $3 }' \
            | sort -u)
        if [ "$actual_value" != "$expected_auth" ]; then
            printf '%s (%s) expected %s=%s.\n' \
                "$scheme_name" "$configuration_name" "$setting" "$expected_auth" >&2
            exit 1
        fi
    done
    for setting in COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW; do
        actual_value=$(printf '%s\n' "$build_settings" \
            | awk -v name="$setting" '$1 == name && $2 == "=" { print $3 }' \
            | sort -u)
        if [ "$actual_value" != NO ]; then
            printf '%s (%s) must keep %s disabled.\n' \
                "$scheme_name" "$configuration_name" "$setting" >&2
            exit 1
        fi
    done
}

assert_email_auth_gates Cosign Release NO
assert_email_auth_gates 'Cosign Demo' Preview YES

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
assert_staff_workspace_switch_disabled 'Cosign Demo' Preview

assert_backend_config() {
    scheme_name="$1"
    configuration_name="$2"
    default_environment="$3"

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
        && [ "$backend_environment" = "$default_environment" ]; then
        return
    fi

    case "$publishable_key" in
        sb_publishable_*) ;;
        *) printf '%s (%s) must use an empty backend or a publishable key.\n' \
            "$scheme_name" "$configuration_name" >&2; exit 1 ;;
    esac
    if [ "$backend_environment" != production ] \
        || [ "$backend_url" != "https://hecmarjdbxnconcipnxp.supabase.co" ]; then
        printf '%s (%s) backend does not match the approved Cosign production project.\n' \
            "$scheme_name" "$configuration_name" >&2
        exit 1
    fi
}

assert_backend_config Cosign Release production
assert_backend_config 'Cosign Demo' Preview development

printf '%s\n' 'Release disables the accountless preview; Cosign Demo Preview enables it for QA.'
printf '%s\n' 'Xcode backend settings are either fail-closed or use the approved project and a publishable key.'
printf '%s\n' 'The Demo Preview exposes sign-in only; signup and password recovery remain disabled.'
