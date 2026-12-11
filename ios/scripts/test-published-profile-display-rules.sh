#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-published-profile-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
source="$repo_root/ios/Cosign/Sources/PublishedProfileService.swift"
profile_view="$repo_root/ios/Cosign/Sources/PublishedProfileView.swift"

# Compile the exact Foundation-only public-content rules used by the app,
# without linking Supabase or requiring an iOS Simulator.
printf '%s\n' 'import Foundation' > "$test_dir/PublishedProfileDisplayRules.swift"
sed -n '/PublishedProfileDisplayRules/,/PublishedProfileKind/ { /PublishedProfileKind/d; p; }' \
  "$source" >> "$test_dir/PublishedProfileDisplayRules.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/PublishedProfileDisplayRules.swift" \
  "$repo_root/ios/Cosign/Tests/PublishedProfileDisplayRulesTests.swift" \
  -o "$test_dir/published-profile-display-tests"
"$test_dir/published-profile-display-tests"

# Keep repeated campaign cards navigable by heading, and identify each
# similarly named VoiceOver action by its published campaign title.
"$swift_compiler" -parse "$profile_view"
python3 - "$profile_view" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("private func publicCampaignCard(")
opening = source.index("{", start)
depth = 0
for index in range(opening, len(source)):
    if source[index] == "{":
        depth += 1
    elif source[index] == "}":
        depth -= 1
        if depth == 0:
            card = source[start:index + 1]
            break
else:
    raise AssertionError("Unclosed public campaign card")

title_start = card.index("Text(displayedTitle)")
title_end = card.index("Text(campaignPaySummary(card))", title_start)
assert ".accessibilityAddTraits(.isHeader)" in card[title_start:title_end]
assert '.accessibilityLabel("View campaign, \\(displayedTitle)")' in card
assert '.accessibilityHint("Opens details for this published campaign.")' in card
print("Published campaign headings and VoiceOver actions passed.")
PY
python3 - "$profile_view" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert ".refreshable { await refresh(preservingContent: true) }" in source
assert "@Environment(\\.scenePhase) private var scenePhase" in source
foreground = source.split(".onChange(of: scenePhase)", 1)[1].split(".toolbar(.hidden", 1)[0]
assert "nextPhase == .active" in foreground and "profile != nil" in foreground
assert "refresh(preservingContent: true)" in foreground, \
    "A profile that was open before backgrounding must refresh when the app returns."
assert "let keepCurrentProfile = preservingContent && profile?.identity.handle == handle" in source
assert "if keepCurrentProfile {\n                refreshFailed = true\n            } else {\n                failed = true\n            }" in source
assert "Couldn’t update. Showing the last loaded profile." in source
assert "brandCampaignsLoading && brandCampaigns.isEmpty" in source
assert "brandCampaignsFailed && brandCampaigns.isEmpty" in source
assert "Couldn’t update campaigns. Showing the last loaded list." in source
print("Published profile refresh preserves current content and recovers inline.")
PY
