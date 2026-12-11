#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-discovery-service.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

service_source="$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryService.swift"
test_source="$test_dir/BrandCreatorDiscoveryPageValidationTests.swift"
{
    printf '%s\n' 'import Foundation'
    sed -n '/^private enum BrandCreatorDiscoveryPageValidation {/,/^}/p' \
        "$service_source" | sed 's/^private //'
    sed -n '/^enum BrandCreatorDiscoveryOwnerPolicy {/,/^}/p' "$service_source"
    sed -n '/^private struct BrandCreatorDiscoveryFitParameters: Encodable {/,/^}/p' \
        "$service_source" | sed 's/^private //'
    cat "$repo_root/ios/tests/brand-creator-discovery-service/BrandCreatorDiscoveryPageValidationTests.swift"
} > "$test_source"

grep -Fq 'BrandCreatorDiscoveryPageValidation.isValidPage(' "$service_source"
grep -Fq 'Set(rows.map { $0.profileID }).count == rows.count' "$service_source"
grep -Fq 'BrandCreatorDiscoveryOwnerPolicy.matches(' "$service_source"
grep -Fq 'CosignBackend.client(accessToken: session.accessToken)' "$service_source"
grep -Fq 'let p_campaign_id: UUID' "$service_source"
grep -Fq 'let p_campaign_version: Int' "$service_source"
grep -Fq 'p_campaign_id: fitRanking.campaignID' "$service_source"
grep -Fq 'p_campaign_version: fitRanking.campaignVersion' "$service_source"
if grep -Fq 'p_fit_criteria' "$service_source"; then
    echo "Brief-fit criteria must come from the server's published campaign version." >&2
    exit 1
fi
grep -Fq 'BrandCreatorDiscoveryService.list(' "$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift"
grep -Fq 'BrandCreatorDiscoveryService.list(' "$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
grep -Fq 'client.auth.authStateChanges' "$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift"
grep -Fq 'TextField("Name, handle, niche", text: $searchText)' "$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift"
grep -Fq '.accessibilityLabel("Search creators by name, handle, or niche")' "$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift"
# Selected published-campaign titles must wrap at accessibility sizes while the
# standard-size picker keeps its compact one-line label.
grep -Fq '.lineLimit(isAccessibilitySize ? nil : 1)' "$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift"
grep -Fq '.frame(maxWidth: isAccessibilitySize ? .infinity : nil,' "$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift"

python3 - "$repo_root/ios/Cosign/Sources/RoleDeskViews.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("@ViewBuilder private var creatorPreview: some View {")
end = source.index("private func creatorPreviewDetail(", start)
preview = source[start:end]
assert "dynamicTypeSize.isAccessibilitySize" in preview
assert "VStack(alignment: .leading, spacing: 8)" in preview
assert "HStack(spacing: 12)" in preview
assert preview.count(".fixedSize(horizontal: false, vertical: true)") == 3
assert 'Text("View profile")' in preview and 'Text("View")' in preview
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)' in preview
assert '.frame(minHeight: 74)' in preview
identity_start = source.index("private func creatorPreviewIdentity(_ creator: BrandDiscoverableCreator)")
identity_end = source.index("private func creatorPreviewPortrait(", identity_start)
identity = source[identity_start:identity_end]
assert identity.count(".fixedSize(horizontal: false, vertical: true)") == 3 and \
       ".lineLimit(" not in identity, \
    "The Brand Desk Creator preview must wrap names, handles, and profile detail at standard sizes."
assert '.accessibilityLabel("View \\(creator.creator_display_name)\'s profile")' in preview
PY

python3 - "$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("private func creatorProfileLink(_ creator: BrandDiscoverableCreator)")
opening = source.index("{", start)
depth = 0
for index in range(opening, len(source)):
    if source[index] == "{":
        depth += 1
    elif source[index] == "}":
        depth -= 1
        if depth == 0:
            link = source[start:index + 1]
            break
else:
    raise AssertionError("Unclosed Creator profile-link declaration")

assert "if stacksCreatorRows" in link, \
    "Compact-width Creator profile rows should use the full-width wrapping presentation."
stacked_start = link.index("if stacksCreatorRows")
stacked_end = link.index("} else {", stacked_start)
stacked = link[stacked_start:stacked_end]
assert 'Text(creator.creator_display_name)' in stacked and \
       'Text("@\\(creator.creator_handle)")' in stacked and \
       '.lineLimit(1)' not in stacked and \
       '.fixedSize(horizontal: false, vertical: true)' in stacked, \
    "Compact-width identity labels should wrap rather than truncate."
standard = link[stacked_end:]
assert '.lineLimit(1)' not in standard and '.lineLimit(2)' not in standard and \
       standard.count('.fixedSize(horizontal: false, vertical: true)') >= 3, \
    "Standard-width profile rows must wrap long names, handles, and visible niches instead of truncating them."
print("Brand Creator Discovery compact profile identity wrapping passed.")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_source" \
    -o "$test_dir/brand-discovery-page-tests"
"$test_dir/brand-discovery-page-tests"

"$swift_compiler" -parse "$service_source"
"$swift_compiler" -parse "$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift"
"$swift_compiler" -parse "$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
