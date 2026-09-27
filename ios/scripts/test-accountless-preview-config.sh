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

printf '%s\n' 'Release disables accountless preview; Cosign Demo Preview enables it for QA.'
