#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-public-profile-links.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
profile_view="$repo_root/ios/Cosign/Sources/PublishedProfileView.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift" \
  "$repo_root/ios/Cosign/Sources/NativeAuthCallbackURL.swift" \
  "$repo_root/ios/Cosign/Tests/NativePublicProfileLinkTests.swift" \
  -framework Security \
  -o "$test_dir/public-profile-link-tests"
"$test_dir/public-profile-link-tests"

python3 - "$repo_root/ios/Cosign/Sources/NativeAuthCallbackURL.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in source
assert "kSecAttrSynchronizable as String: kCFBooleanFalse as Any" in source
assert '"expected_owner_id"' in source and '"url"' in source
print("Pending workspace-link Keychain scope and device-only settings passed.")
PY

"$swift_compiler" -parse "$profile_view"

python3 - "$repo_root/web/src/app/.well-known/apple-app-site-association/route.ts" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert '"/profiles/*"' in source, "Published profile URLs need Universal Link association."
assert '"/campaigns/????????-????-????-????-????????????"' in source
assert '{ "/": "/support" }' in source
assert '{ "/": "/app/support", "?": "ticket=????????-????-????-????-????????????" }' in source
assert '{ "/": "/app/support", "?": { mode: "contact", ticket: "????????-????-????-????-????????????" } }' in source
assert '"/auth/tiktok/callback"' in source, "Existing TikTok callback association must remain."
assert '"DFJXDBVT57.com.join-cosign.ios"' in source, "AASA must target the production iOS app ID."
PY

python3 - "$profile_view" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("private func creatorReviewSummary(")
opening = source.index("{", start)
depth = 0
for index in range(opening, len(source)):
    if source[index] == "{":
        depth += 1
    elif source[index] == "}":
        depth -= 1
        if depth == 0:
            summary = source[start:index + 1]
            break
else:
    raise AssertionError("Unclosed Creator review summary declaration")

assert "if dynamicTypeSize.isAccessibilitySize" in summary and \
       summary.count('Text("Brand ratings")') == 2, \
    "The Creator review summary should place its audience label below the rating at accessibility sizes."
assert '.fixedSize(horizontal: false, vertical: true)' in summary and \
       '.frame(maxWidth: .infinity, alignment: .leading)' in summary, \
    "The campaign-count label should wrap and use the available accessibility-width column."
print("Published Creator review summary layout checks passed.")
PY

printf '%s\n' "Native profile, campaign, and Support link checks passed."
