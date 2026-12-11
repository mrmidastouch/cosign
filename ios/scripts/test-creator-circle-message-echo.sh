#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorCirclesPanel.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-circle-message-echo.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$source" "$test_dir/CreatorCircleMessageEcho.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
declarations = [
    "enum CreatorCircleMessageEchoStatus",
    "struct CreatorCircleMessageEcho",
    "enum CreatorCircleMessageEchoPolicy",
]
extracted = ["import Foundation", ""]
for declaration in declarations:
    start = source.index(declaration)
    opening = source.index("{", start)
    depth = 0
    end = None
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                end = index + 1
                break
    assert end is not None, declaration
    extracted.append(source[start:end])
    extracted.append("")
Path(sys.argv[2]).write_text("\n".join(extracted))

assert "stageMessageEcho(newAttempt, ownerID: userID, status: .sending)" in source
assert "stageMessageEcho(pending, ownerID: userID, status: .sending)" in source
assert "status: .sent," in source
assert "status: .unconfirmed" in source
assert "clearMessageEcho(for: attempt)" in source
assert "serverMessageID: result.resourceID" in source
assert "visibleMessageIDs: Set(page.messages.map(\\.message_id))" in source
assert 'accessibilityIdentifier("creator.circle.message-echo")' in source
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorCircleMessageEcho.swift" \
  "$repo_root/ios/Cosign/Tests/CreatorCircleMessageEchoTests.swift" \
  -o "$test_dir/creator-circle-message-echo-tests"
"$test_dir/creator-circle-message-echo-tests"

"$swift_compiler" -frontend -parse "$source"
