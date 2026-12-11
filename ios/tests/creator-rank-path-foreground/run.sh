#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-rank-path-foreground.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/CreatorRankPathView.swift"
service_source="$repo_root/ios/Cosign/Sources/CreatorRankPathService.swift"
policy_source="$test_dir/CreatorRankPathRefreshPolicy.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source" "$service_source"

python3 - "$view_source" "$service_source" "$policy_source" <<'PY'
from pathlib import Path
import sys

view_path, service_path, policy_path = map(Path, sys.argv[1:])
view = view_path.read_text()
service = service_path.read_text()

for contract in (
    "@Environment(\\.scenePhase) private var scenePhase",
    ".onChange(of: scenePhase) { previousPhase, nextPhase in",
    "CreatorRankPathRefreshPolicy.shouldRefreshOnForeground(",
    "Task { await load() }",
    ".task { await load() }",
    ".task { await watchAuthChanges() }",
    "loadGeneration += 1",
    "request == loadGeneration",
    "CreatorRankPathOwnerPolicy.acceptsResult(",
    "CreatorRankPathOwnerPolicy.matchesOwner(",
    "CreatorRankPathOwnerPolicy.ownerChanged(",
    "resetForOwnerChange(to: nextOwnerID)",
    "snapshot = nil",
    "CreatorRankPathService.load(accessToken: session.accessToken)",
):
    assert contract in view, f"Missing rank path foreground refresh contract: {contract}"

def declaration(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed declaration: {marker}")

policy_path.write_text(
    "import Foundation\n\n"
    + declaration(view, "enum CreatorRankPathRefreshPolicy {")
    + "\n\n"
    + declaration(view, "enum CreatorRankPathOwnerPolicy {")
    + "\n"
)

auth_watch = view.split("private func watchAuthChanges() async {", 1)[1].split(
    "private func resetForOwnerChange", 1
)[0]
assert "client.auth.authStateChanges" in auth_watch
assert "event != .initialSession" in auth_watch
assert "CreatorRankPathOwnerPolicy.ownerChanged(" in auth_watch
assert "if nextOwnerID != nil { await load() }" in auth_watch
assert 'static func load(accessToken: String)' in service
assert 'CosignBackend.client(accessToken: accessToken)' in service
print("Creator rank path owner-scope and refresh contracts passed.")

print("Creator rank path view refresh contracts passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" \
    "$repo_root/ios/tests/creator-rank-path-foreground/CreatorRankPathRefreshPolicyTests.swift" \
    -o "$test_dir/creator-rank-path-refresh-policy-tests"
"$test_dir/creator-rank-path-refresh-policy-tests"
