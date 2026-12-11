#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorBoardView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-board-pagination.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)

"$swift_compiler" -frontend -parse "$source"
{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum CreatorBoardPaginationPolicy {/,/^}/p' "$source"
} > "$test_dir/CreatorBoardPaginationPolicy.swift"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CreatorBoardPaginationPolicy.swift" \
    "$repo_root/ios/Cosign/Tests/CreatorBoardPaginationPolicyTests.swift" \
    -o "$test_dir/creator-board-pagination-tests"
"$test_dir/creator-board-pagination-tests"

python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()

def block(marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed block: {marker}")

button_start = source.index("Button {\n                    Task { await loadMore() }")
button_end = source.index(".accessibilityHint(", button_start)
button = source[button_start:button_end]
load_more = block("@MainActor private func loadMore() async {")
assert "CreatorBoardPaginationPolicy.canLoadMore(" in button, \
    "The Load more control must reflect current refresh and paging state."
assert "CreatorBoardPaginationPolicy.canLoadMore(" in load_more, \
    "The request itself must reject use of a stale cursor during refresh."
assert "let newPageCards = page.cards.filter { !existingCampaignIDs.contains($0.campaign_id) }" in load_more, \
    "A page overlapping the visible cursor window must not re-render an existing campaign."
assert "incoming: newItems" in load_more and "id: { $0.card.campaign_id }" in load_more, \
    "The merge must keep campaign identity unique across all loaded pages."
assert "for: newPageCards, generation: request" in load_more, \
    "Status lookups should run only for newly appended campaigns."
print("Creator Board pagination wiring checks passed.")
PY
