#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
panel="$repo_root/ios/Cosign/Sources/CreatorTikTokConnectionPanel.swift"
test_source="$repo_root/ios/tests/tiktok-profile-recovery/TikTokProfileRecoveryTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-tiktok-profile-recovery.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

xcrun swiftc -frontend -parse "$panel"

python3 - "$panel" "$test_source" "$test_dir/TikTokProfileRecoveryTests.swift" <<'PY'
from pathlib import Path
import sys

panel, test, output = map(Path, sys.argv[1:])
source = panel.read_text()


def declaration(marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for end in range(opening, len(source)):
        if source[end] == "{":
            depth += 1
        elif source[end] == "}":
            depth -= 1
            if depth == 0:
                return source[start:end + 1]
    raise AssertionError(f"Unclosed Swift declaration: {marker}")


assert ".task(id: expectedOwnerID) { await watchSession() }" in source
assert ".task(id: scenePhase == .active ? displayedSession : nil)" in source
assert "for await _ in client.auth.authStateChanges" in source
assert 'accessibilityIdentifier("creator.tiktok.check-connection")' in source
assert 'Check TikTok connection' in source
assert 'Checks the saved setup in Cosign without opening TikTok.' in source
assert 'Button("Discard saved setup")' in source
assert 'accessibilityIdentifier("creator.tiktok.discard-setup")' in source
assert source.index("if awaitingRecovery || checkingSavedSetup {") < source.index("} else if statusNeedsConfirmation {")
assert 'status == .disconnected, !awaitingRecovery' in source
assert "connectForPerformance" not in source
assert ".performance" not in declaration("private func checkSavedSetup()")

markers = (
    "private struct Operation {",
    "private var connecting:",
    "private var checkingSavedSetup:",
    "private var awaitingRecovery:",
    "private var connectedInCurrentAttempt:",
    "private var hasConnectedAccount:",
    "private var statusNeedsConfirmation:",
    "private var statusMessage:",
    "private func connect()",
    "private func checkSavedSetup()",
    "private func discardSavedSetup()",
    "private func updateDisplayedSession()",
    "private func isCurrent(",
    "private func finish(",
)
methods = "\n\n    ".join(declaration(marker) for marker in markers)
output.write_text(test.read_text().replace("// Insert production panel methods.", methods))
PY

xcrun swiftc -swift-version 6 -parse-as-library -module-cache-path "$test_dir/module-cache" \
    "$test_dir/TikTokProfileRecoveryTests.swift" -o "$test_dir/tiktok-profile-recovery"
"$test_dir/tiktok-profile-recovery"
