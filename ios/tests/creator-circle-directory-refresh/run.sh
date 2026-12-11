#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
sources="$repo_root/ios/Cosign/Sources"
fixture="$repo_root/ios/tests/creator-circle-directory-refresh/CreatorCircleDirectoryRefreshTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-circle-directory-refresh.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$sources" "$fixture" "$test_dir/CompiledTests.swift" <<'PY'
from pathlib import Path
import sys

sources, fixture, output = map(Path, sys.argv[1:])
backend = (sources / "CosignBackend.swift").read_text()
service = (sources / "CreatorCirclesService.swift").read_text()
panel = (sources / "CreatorCirclesPanel.swift").read_text()
community = (sources / "CreatorCommunityView.swift").read_text()


def declaration(source, marker):
    start = source.index(marker)
    depth = 0
    for index in range(source.index("{", start), len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed production declaration: {marker}")


types = [
    declaration(backend, "enum EmailRecoverySessionPolicy {"),
    *(declaration(service, marker) for marker in (
        "enum CreatorCircleTextLimit {", "enum CreatorCircleFocus:", "enum CreatorCircleVisibility:",
        "enum CreatorCircleRole:", "struct CreatorCircle: Decodable", "struct CreatorJoinedCircleCursor:",
        "struct CreatorJoinedCirclePage {", "struct CreatorCircleDirectorySnapshot {", "private func hasControls(",
        "private enum CreatorCircleDate {", "enum CreatorCircleServiceError:", "enum CreatorCircleActionOwnerPolicy {",
        "private struct CircleListParameters:", "private struct JoinedCirclePageParameters:",
        "private struct CircleSearchParameters:",
    )),
]

service_body = [declaration(service, marker) for marker in (
    "private struct OwnerRequestContext {", "private static func directory(_ context:",
    "private static func joinedCircles(", "private static func searchPublic(", "static func refreshDirectory(",
    "private static func ownerRequestContext(", "private static func verifyOwner(",
)]
types.append("enum CreatorCirclesService {\n" + "\n".join(service_body) + "\n}")

panel_body = [declaration(panel, marker) for marker in (
    "private var pendingCircleIDs:", "private var pendingMembershipRefreshOwnerID:",
    "@MainActor private func refreshDirectoryWhilePending(", "@MainActor private func refreshPendingMemberships(",
)]
assert ".task(id: pendingMembershipRefreshOwnerID) { await refreshDirectoryWhilePending() }" in panel
assert "isVisible" in declaration(panel, "private var pendingMembershipRefreshOwnerID:")
assert "isVisible: section == .circles" in community
assert 'Label("Request sent · awaiting approval"' in panel
assert 'Text("Request to join")' in panel and '"Open Circle"' in panel

auth_body = [declaration(backend, marker) for marker in (
    "static var activeRecoveryIdentity:", "static func recoveryIdentity(",
)]
compiled = fixture.read_text()
for marker, declarations in (
    ("// The runner inserts the production declarations here.", types),
    ("// The runner inserts the production Auth identity methods here.", auth_body),
    ("// The runner inserts the production panel refresh methods here.", panel_body),
):
    assert compiled.count(marker) == 1, f"Missing fixture insertion point: {marker}"
    compiled = compiled.replace(marker, "\n\n".join(declarations))
output.write_text(compiled)
PY

xcrun swiftc -swift-version 6 -parse-as-library -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CompiledTests.swift" -o "$test_dir/creator-circle-directory-refresh-tests"
"$test_dir/creator-circle-directory-refresh-tests"
