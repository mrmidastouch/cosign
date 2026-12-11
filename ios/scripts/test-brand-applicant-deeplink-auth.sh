#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/BrandApplicantDeepLinkView.swift"
tests="$repo_root/ios/Cosign/Tests/BrandApplicantDeepLinkAuthPolicyTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-applicant-deeplink-auth.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$view" "$test_dir/BrandApplicantDeepLinkAuthPolicy.swift" <<'PY'
from pathlib import Path
import sys

view_path, policy_path = map(Path, sys.argv[1:])
view = view_path.read_text()
marker = "enum BrandApplicantDeepLinkAuthPolicy {"
start = view.index(marker)
opening = view.index("{", start)
depth = 0
for index in range(opening, len(view)):
    if view[index] == "{":
        depth += 1
    elif view[index] == "}":
        depth -= 1
        if depth == 0:
            policy_path.write_text("import Foundation\n\n" + view[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed BrandApplicantDeepLinkAuthPolicy declaration")

for required in (
    ".task { await watchAuthChanges() }",
    "detailOwnerID: detailOwnerID,",
    "stateOwnerID: authenticatedOwnerID,",
    "activeOwnerID: activeOwnerID",
    "detailApplicationID: detailApplicationID,",
    "detailCampaignID: detailCampaignID,",
    "detailWorkspaceID: detailWorkspaceID,",
    "if result != nil {\n                detailOwnerID = requestOwnerID",
    "activeOwnerID: activeAuthenticatedOwnerID(),",
    "await synchronizeAuthenticatedOwner(to: nextOwnerID)",
    "detail = nil\n        detailOwnerID = nil\n        detailApplicationID = nil\n        detailCampaignID = nil\n        detailWorkspaceID = nil\n        resolution = nextOwnerID == nil ? .signInRequired : .loading",
):
    assert required in view, f"Missing deep-link identity-safety wiring: {required}"

assert view.count("guard responseIsCurrent(") == 5, \
    "Success and every failure response must be discarded after an identity or route change."
print("Brand applicant deep-link identity-safety wiring checks passed.")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/BrandApplicantDeepLinkAuthPolicy.swift" \
  "$tests" \
  -o "$test_dir/brand-applicant-deeplink-auth-tests"
"$test_dir/brand-applicant-deeplink-auth-tests"

"$swift_compiler" -frontend -parse "$view" "$tests"
git -C "$repo_root" diff --check -- \
  ios/Cosign/Sources/BrandApplicantDeepLinkView.swift \
  ios/Cosign/Tests/BrandApplicantDeepLinkAuthPolicyTests.swift \
  ios/scripts/test-brand-applicant-deeplink-auth.sh
printf '%s\n' "Brand applicant deep-link auth policy, Swift parse, and diff checks passed."
