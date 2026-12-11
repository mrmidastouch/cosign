#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -parse "$source"

python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text().split("struct BrandProfileEditorView: View", 1)[0]
assert 'Text(accountAndAppSummary)' in source
assert 'accessibilityIdentifier("creator-profile.settings-summary")' in source

start = source.index('private var accountAndAppSummary: String')
opening = source.index('{', start)
depth = 0
for index in range(opening, len(source)):
    if source[index] == '{':
        depth += 1
    elif source[index] == '}':
        depth -= 1
        if depth == 0:
            summary = source[start:index + 1]
            break
else:
    raise AssertionError("Unclosed Creator settings summary")

assert 'CosignBackend.notificationPreferencesEnabled' in summary
assert '"Notifications, appearance, support, and account"' in summary
assert '"Appearance, support, and account"' in summary
print("Creator settings summary matches the routes visible under its disclosure.")
PY
