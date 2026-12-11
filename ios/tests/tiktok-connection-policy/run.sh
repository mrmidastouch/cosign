#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-tiktok-policy.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
source="$repo_root/ios/Cosign/Sources/NativeTikTokConnectionPolicy.swift"
service="$repo_root/ios/Cosign/Sources/NativeTikTokConnectionService.swift"
auth_source="$repo_root/ios/Cosign/Sources/CosignBackend.swift"
tests="$repo_root/ios/tests/tiktok-connection-policy/TikTokConnectionPolicyTests.swift"
recovery_tests="$repo_root/ios/tests/tiktok-connection-policy/TikTokSavedSetupTests.swift"

"$swift_compiler" -parse "$source" "$tests"
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$source" "$tests" \
    -o "$test_dir/tiktok-connection-policy-tests"
"$test_dir/tiktok-connection-policy-tests"
echo "TikTok connection policy checks passed."

python3 - "$service" "$auth_source" "$recovery_tests" "$test_dir/TikTokSavedSetupTests.swift" <<'PY'
from pathlib import Path
import sys

service, auth, fixture, output = map(Path, sys.argv[1:])
source = service.read_text()
auth_source = auth.read_text()


def declaration(text, signature):
    start = text.index(signature)
    opening = text.index("{", start)
    depth = 0
    for end in range(opening, len(text)):
        if text[end] == "{":
            depth += 1
        elif text[end] == "}":
            depth -= 1
            if depth == 0:
                return text[start:end + 1]
    raise AssertionError(f"Unclosed declaration: {signature}")


service_methods = [
    declaration(source, marker)
    for marker in (
        "static func resumeSavedSetup(",
        "static func discardSavedSetup(",
        "private static func resolveSavedSetup(",
        "private static func readCompletion(",
        "private static func configured(for scope:",
        "private static func sessionIsCurrent(",
    )
]
assert "SHA256.hash(data: Data(validated.state.utf8))" in source
assert "targetConnectionID: targetConnectionID, sessionID: sessionID, savedAt: Date()" in source
assert source.index("try keychain.save(completion)") < source.index("let result = await completeAuthorization(")

declarations = [
    declaration(auth_source, "enum EmailRecoverySessionPolicy {"),
    declaration(source, "private struct NativeTikTokCompletionReceiptParameters:"),
    declaration(source, "private struct NativeTikTokCompletionReceipt:"),
    declaration(source, "enum NativeTikTokConnectionOutcome:"),
    declaration(source, "@MainActor\nprivate struct NativeTikTokSetupKeychain {"),
]
auth_methods = [declaration(auth_source, marker) for marker in (
    "static var activeRecoveryIdentity:",
    "static func recoveryIdentity(",
)]
output.write_text(fixture.read_text()
    .replace("// Insert production types.", "\n\n".join(declarations))
    .replace("// Insert production identity methods.", "\n\n    ".join(auth_methods))
    .replace("// Insert production recovery methods.", "\n\n    ".join(service_methods)))
PY

"$swift_compiler" \
    -swift-version 6 \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$source" "$test_dir/TikTokSavedSetupTests.swift" \
    -o "$test_dir/tiktok-saved-setup-tests"
"$test_dir/tiktok-saved-setup-tests"

sh "$repo_root/ios/tests/tiktok-profile-recovery/run.sh"
