#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source_file="$repo_root/ios/Cosign/Sources/CreatorCirclesPanel.swift"
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -frontend -parse "$source_file"

python3 - "$source_file" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("result = .success(try await CreatorCirclesService.joinRequests(")
end = source.index("@MainActor private func loadNotifiedJoinRequest(", start)
join_request_load = source[start:end]
result_guards, outcome = join_request_load.split("switch result", 1)
assert "requestID == roomRequestID, selectedCircleID == circleID" in result_guards
assert "userID == expectedOwnerID else { return }" in result_guards
assert "guard await isCurrentOwner(expectedOwnerID) else" in result_guards
assert "clearAccountScopedDataAfterOwnerCheckFailure(expectedOwnerID: expectedOwnerID)" in result_guards
assert result_guards.rindex("requestID == roomRequestID, selectedCircleID == circleID") > result_guards.index("await isCurrentOwner(expectedOwnerID)")
failure = outcome.split("case .failure(let error):", 1)[1]
assert 'if (error as? PostgrestError)?.code == "42501" { clearJoinRequests() }' in failure
assert "joinRequestsFailed = true" in failure
print("Creator Circle join-request failure owner-fence checks passed.")
PY
