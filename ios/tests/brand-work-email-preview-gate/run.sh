#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-work-email-preview-gate.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

service_source="$repo_root/ios/Cosign/Sources/OnboardingDraftService.swift"
test_source="$repo_root/ios/tests/brand-work-email-preview-gate/BrandWorkEmailVerificationPreviewPolicyTests.swift"
policy_source="$test_dir/BrandWorkEmailVerificationAvailability.swift"
host_policy_source="$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift"
project_file="$repo_root/ios/Cosign.xcodeproj"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$service_source" "$test_source"

python3 - "$service_source" "$policy_source" "$host_policy_source" <<'PY'
from pathlib import Path
import sys

service_path, policy_path, host_policy_path = map(Path, sys.argv[1:])
service = service_path.read_text()
host_policy = host_policy_path.read_text()

def declaration(marker):
    start = service.index(marker)
    opening = service.index("{", start)
    depth = 0
    for index in range(opening, len(service)):
        if service[index] == "{":
            depth += 1
        elif service[index] == "}":
            depth -= 1
            if depth == 0:
                return service[start:index + 1]
    raise AssertionError(f"Unclosed declaration: {marker}")

policy_path.write_text("\n\n".join([
    "import Foundation", host_policy,
    declaration("enum BrandWorkEmailVerificationError:"),
    declaration("enum BrandWorkEmailVerificationAvailability {"),
    declaration("enum BrandWorkEmailVerificationRetryPolicy {"),
]))

property_start = service.index("static var brandWorkEmailVerificationEnabled: Bool {")
property_end = service.index("\n    }", property_start)
runtime_property = service[property_start:property_end]
assert "BrandWorkEmailVerificationAvailability.isEnabled(" in runtime_property
assert "info: Bundle.main.infoDictionary ?? [:]" in runtime_property
assert "productionAuthAvailable: CosignBackend.productionAuthAvailable" in runtime_property
consume = declaration("static func consumeBrandWorkEmailVerification(")
assert consume.index("brandWorkEmailVerificationEnabled") < consume.index("CosignBackend.publicClient")
assert consume.index("let request = BrandWorkEmailVerificationConsumeRequest(token: token)") < consume.index(
    "BrandWorkEmailVerificationRetryPolicy.verify"
)
assert '"brand-work-email-verification", options: .init(body: request)' in consume
assert 'case "email_changed": throw BrandWorkEmailVerificationError.emailChanged' in consume
send = declaration("static func requestBrandWorkEmailVerification(")
assert send.index("guard brandWorkEmailVerificationEnabled") < send.index("requestContext(expectedOwnerID:")
assert send.index("guard brandWorkEmailVerificationEnabled") < send.index(
    'functions.invoke(\n                "brand-work-email-verification"'
)
print("Brand work-email Release/Preview gate wiring checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" \
    "$test_source" \
    -o "$test_dir/brand-work-email-preview-gate-tests"
"$test_dir/brand-work-email-preview-gate-tests"

read_setting() {
    setting_name="$1"
    settings_text="$2"
    printf '%s\n' "$settings_text" \
        | awk -v name="$setting_name" '$1 == name && $2 == "=" { print $3 }' \
        | sort -u
}

assert_setting() {
    setting_name="$1"
    expected="$2"
    settings_text="$3"
    actual=$(read_setting "$setting_name" "$settings_text")
    if [ "$actual" != "$expected" ]; then
        printf 'Expected %s=%s, got %s.\n' \
            "$setting_name" "$expected" "${actual:-unset}" >&2
        exit 1
    fi
}

release_settings=$(xcodebuild \
    -project "$project_file" \
    -target Cosign \
    -configuration Release \
    -sdk iphonesimulator \
    -showBuildSettings 2>/dev/null)
assert_setting COSIGN_BACKEND_ENVIRONMENT production "$release_settings"
assert_setting COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION NO "$release_settings"
assert_setting COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW NO "$release_settings"
assert_setting COSIGN_ENABLE_IOS_WORKSPACES NO "$release_settings"

release_opt_in_settings=$(xcodebuild \
    -project "$project_file" \
    -target Cosign \
    -configuration Release \
    -sdk iphonesimulator \
    -showBuildSettings \
    COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION=YES 2>/dev/null)
assert_setting COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION YES "$release_opt_in_settings"
assert_setting COSIGN_ENABLE_IOS_WORKSPACES NO "$release_opt_in_settings"

preview_settings=$(xcodebuild \
    -project "$project_file" \
    -target Cosign \
    -configuration Preview \
    -sdk iphonesimulator \
    -showBuildSettings 2>/dev/null)
assert_setting COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION NO "$preview_settings"
assert_setting COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW YES "$preview_settings"

printf '%s\n' 'Release defaults to NO; CLI opt-in resolves to YES while Production workspaces remain NO; Preview uses its separate YES flag.'
