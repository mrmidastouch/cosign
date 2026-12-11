#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorBoardView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-board-foreground.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)

"$swift_compiler" -frontend -parse "$source"
{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum CreatorBoardApplicationStatusRealtimePolicy {/,/^}/p' "$source"
    sed -n '/^enum CreatorBoardForegroundRefreshPolicy {/,/^}/p' "$source"
} > "$test_dir/CreatorBoardForegroundRefreshPolicy.swift"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CreatorBoardForegroundRefreshPolicy.swift" \
    "$repo_root/ios/Cosign/Tests/CreatorBoardForegroundRefreshPolicyTests.swift" \
    -o "$test_dir/creator-board-foreground-refresh-tests"
"$test_dir/creator-board-foreground-refresh-tests"

python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert ".onChange(of: scenePhase) { previousPhase, nextPhase in" in source
assert "CreatorBoardForegroundRefreshPolicy.shouldRefresh(" in source
assert "Task { await refresh(retainExistingResults: true) }" in source
assert "guard case .unsubscribed = status, hasSubscribed else { continue }" in source
assert "CreatorBoardApplicationStatusRealtimePolicy.reconnectGraceNanoseconds" in source
assert "CreatorBoardApplicationStatusRealtimePolicy.shouldReplaceUnsubscribedChannel(" in source
assert "realtimeConnectionGeneration += 1" in source
print("Creator Board foreground refresh wiring checks passed.")
PY
