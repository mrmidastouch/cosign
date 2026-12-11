#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-daily-featured.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/CreatorDailyFeaturedPreferenceView.swift"
policy_source="$test_dir/CreatorDailyFeaturedDay.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source"

python3 - "$view_source" "$policy_source" <<'PY'
from pathlib import Path
import sys

view_path, policy_path = map(Path, sys.argv[1:])
source = view_path.read_text()
marker = "enum CreatorDailyFeaturedDay {"
start = source.index(marker)
opening = source.index("{", start)
depth = 0
for index in range(opening, len(source)):
    if source[index] == "{":
        depth += 1
    elif source[index] == "}":
        depth -= 1
        if depth == 0:
            policy_path.write_text("import Foundation\n\n" + source[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed CreatorDailyFeaturedDay declaration")

for contract in (
    ".task(id: scenePhase == .active) { await refreshForDailyRotation() }",
    "CreatorDailyFeaturedDay.nextBoundary(after: Date())",
    "featuredUTCDay != CreatorDailyFeaturedDay.key(for: Date())",
    "guard event != .initialSession else { continue }",
):
    assert contract in source, f"Missing daily feature refresh contract: {contract}"

context_marker = 'Text(context.replacingOccurrences(of: "_", with: " "))'
context_start = source.index(context_marker)
context_end = source.index("\n                    }", context_start)
context_presentation = source[context_start:context_end]
assert ".fixedSize(horizontal: false, vertical: true)" in context_presentation, \
    "Featured profile context should wrap fully at narrow widths and accessibility text sizes."
assert ".lineLimit(1)" not in context_presentation, \
    "Featured profile context should not be truncated to one line."
print("Creator daily featured refresh wiring passed")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" \
    "$repo_root/ios/tests/creator-daily-featured/CreatorDailyFeaturedDayTests.swift" \
    -o "$test_dir/creator-daily-featured-tests"
"$test_dir/creator-daily-featured-tests"
