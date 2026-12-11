#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-login-streak-cache.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

source="$repo_root/ios/Cosign/Sources/CreatorProgressionService.swift"
swift_compiler=$(xcrun --find swiftc)

python3 - "$source" "$test_dir/CheckInCachePolicies.swift" <<'PY'
from pathlib import Path
import sys

source_path, output_path = map(Path, sys.argv[1:])
source = source_path.read_text()
backend = source_path.with_name("CosignBackend.swift").read_text()

def declaration(marker: str) -> str:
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
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

required = (
    "@MainActor private static var cachedCheckIn",
    "@MainActor private static var inFlightCheckIns",
    "CreatorLoginStreakCheckInCachePolicy.canReuse(",
    "CreatorLoginStreakCheckInCachePolicy.canShareInFlight(",
    "initialTimeZoneIdentifier: timeZoneIdentifier",
    "snapshot.local_date == today",
    "snapshot.time_zone == preference.time_zone",
    "CreatorProgressionServiceError.accountChanged",
    "let session = try await client.auth.session",
    "let accessToken = session.accessToken",
    "let task = Task { try await checkIn(accessToken: accessToken) }",
    "private static func checkIn(accessToken: String)",
    "let sessionClient = try CosignBackend.client(accessToken: accessToken)",
)
for text in required:
    assert text in source, f"Missing native check-in cache behavior: {text}"

dispatch_guards = source.count("CreatorLoginStreakCheckInCachePolicy.canDispatch(")
assert dispatch_guards == 2, "Check-in must validate the owner after preference lookup and immediately before dispatch."
request_client = backend.split("static func client(accessToken:", 1)[1].split(
    "/// Creates an Auth client", 1
)[0]
assert "auth: .init(accessToken: { accessToken })" in request_client, \
    "The check-in RPC client must retain the initiating account token across auth switches."
assert "global: .init(session: session)" in request_client, \
    "The check-in RPC client must retain its isolated request session."

output_path.write_text(
    "import Foundation\n\n"
    + declaration("struct CreatorLoginStreakSnapshot: Decodable, Sendable {")
    + "\n\n"
    + declaration("struct CreatorLoginStreakCheckInCacheEntry {")
    + "\n\n"
    + declaration("struct CreatorLoginStreakCheckInRequestKey: Equatable {")
    + "\n\n"
    + declaration("enum CreatorLoginStreakCheckInCachePolicy {")
    + "\n"
)
print("Creator login streak check-in cache wiring checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CheckInCachePolicies.swift" \
    "$repo_root/ios/tests/creator-login-streak-cache/CheckInCachePolicyTests.swift" \
    -o "$test_dir/check-in-cache-tests"
"$test_dir/check-in-cache-tests"

"$swift_compiler" -frontend -parse "$source"
