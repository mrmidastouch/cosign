#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-deadline.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

presentation_source="$repo_root/ios/Cosign/Sources/CampaignIntakePresentation.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse \
    "$presentation_source" \
    "$repo_root/ios/Cosign/Sources/CreatorDealsView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift" \
    "$repo_root/ios/Cosign/Sources/CreatorCampaignCalendarView.swift" \
    "$repo_root/ios/Cosign/Sources/PublicCampaignDetailView.swift"

python3 - "$presentation_source" "$repo_root" "$test_dir/CampaignDeadlinePresentation.swift" <<'PY'
from pathlib import Path
import sys

presentation_path, root, extracted_path = map(Path, sys.argv[1:])
source = presentation_path.read_text()
marker = "enum CampaignDeadlinePresentation {"
start = source.index(marker)
opening = source.index("{", start)
depth = 0
for index in range(opening, len(source)):
    if source[index] == "{":
        depth += 1
    elif source[index] == "}":
        depth -= 1
        if depth == 0:
            extracted_path.write_text("import Foundation\n\n" + source[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed campaign deadline presentation helper")

checks = {
    "ios/Cosign/Sources/CreatorDealsView.swift": "CampaignDeadlinePresentation.label(dueAt)",
    "ios/Cosign/Sources/CreatorDealWorkspaceView.swift": "CampaignDeadlinePresentation.label(dueAt)",
    "ios/Cosign/Sources/CreatorCampaignCalendarView.swift": "CampaignDeadlinePresentation.label(item.due_at)",
    "ios/Cosign/Sources/PublicCampaignDetailView.swift": "CampaignDeadlinePresentation.label(value)",
}
for relative, expected in checks.items():
    if expected not in (root / relative).read_text():
        raise AssertionError(f"{relative} must use the shared exact-deadline label")

editor = (root / "ios/Cosign/Sources/BrandCampaignDraftEditorView.swift").read_text()
if "displayedComponents: [.date, .hourAndMinute]" not in editor:
    raise AssertionError("The Brand campaign editor no longer captures an exact deadline time")
print("Campaign deadline display wiring passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CampaignDeadlinePresentation.swift" \
    "$repo_root/ios/tests/campaign-deadline-presentation/CampaignDeadlinePresentationTests.swift" \
    -o "$test_dir/campaign-deadline-presentation-tests"
"$test_dir/campaign-deadline-presentation-tests"
