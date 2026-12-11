#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/CreatorFriendsService.swift"
view="$repo_root/ios/Cosign/Sources/CreatorCommunityView.swift"
test_source="$repo_root/ios/Cosign/Tests/CreatorFriendListOwnerPolicyTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-friend-list-owner.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$service" "$view" "$test_dir/PolicyTests.swift" <<'PY'
from pathlib import Path
import sys

service = Path(sys.argv[1]).read_text()
view = Path(sys.argv[2]).read_text()
start = service.index("enum CreatorFriendListOwnerPolicy {")
opening = service.index("{", start)
depth = 0
end = None
for index in range(opening, len(service)):
    if service[index] == "{":
        depth += 1
    elif service[index] == "}":
        depth -= 1
        if depth == 0:
            end = index + 1
            break
assert end is not None
Path(sys.argv[3]).write_text("import Foundation\n\n" + service[start:end] + "\n")

assert "CreatorFriendListOwnerPolicy.accepts(" in view
assert "loadBlocked(request: blockedRequest, expectedOwnerID: actorID)" in view
assert "loadBlocked(request: blockedGeneration, expectedOwnerID: expectedOwnerID)" in view
assert "bucket: requestedBucket.rawValue, expectedOwnerID: actorID" in view
assert "CreatorFriendsService.blocked(" in view and "expectedOwnerID: expectedOwnerID" in view
assert "reconcileAccountAfterOwnerCheck(" in view
assert view.count("CreatorFriendListOwnerPolicy.accepts(") >= 8
PY

xcrun swiftc -frontend -parse "$service" "$view"
xcrun swiftc -parse-as-library \
  "$test_dir/PolicyTests.swift" \
  "$test_source" \
  -o "$test_dir/policy-tests"
"$test_dir/policy-tests"
echo "Creator friend list owner-scope regression checks passed."
