#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorCirclesPanel.swift"

xcrun swiftc -frontend -parse "$source"
python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("private func joinRequestProfileLink(_ request: CreatorCircleJoinRequest)")
end = source.index("private func joinRequestIdentity(_ request: CreatorCircleJoinRequest)", start)
link = source[start:end]

assert "CreatorFriendProfileView(profileID: request.profile_id)" in link, \
    "Keep the reviewer's existing profile destination."
assert ".frame(minHeight: 44, alignment: .leading)" in link, \
    "Give the join-request profile link at least a 44pt vertical hit target."
assert ".contentShape(Rectangle())" in link, \
    "Keep the complete identity label tappable."
assert '.accessibilityLabel("View \\(request.display_name)’s profile")' in link and \
       '.accessibilityHint("Opens the Creator profile before you decide.")' in link, \
    "Preserve the identity-specific VoiceOver label and decision-context hint."

identity_start = source.index("private func joinRequestIdentity(_ request: CreatorCircleJoinRequest)")
identity_end = source.index("@ViewBuilder\n    private func joinRequestMetadata", identity_start)
identity = source[identity_start:identity_end]
assert "Text(request.display_name)" in identity and "Text(\"@\\(request.handle)\")" in identity, \
    "Keep both display name and handle visible in the profile link."
assert identity.count(".fixedSize(horizontal: false, vertical: true)") == 2, \
    "Allow long display names and handles to wrap vertically."

actions_start = source.index("private func joinRequestActions(room: CreatorCircleRoom, request: CreatorCircleJoinRequest)")
actions_end = source.index("private func approveJoinRequestButton(", actions_start)
actions = source[actions_start:actions_end]
assert "if dynamicTypeSize.isAccessibilitySize" in actions and \
       "VStack(spacing: 9)" in actions and "HStack(spacing: 9)" in actions, \
    "Keep decisions separated vertically at accessibility sizes and compact side-by-side otherwise."
for marker in ("private func approveJoinRequestButton(", "private func declineJoinRequestButton("):
    start = source.index(marker)
    end = source.index("\n    }", start) + len("\n    }")
    button = source[start:end]
    assert "minHeight: 44" in button and ".disabled(isActionLocked)" in button, \
        "Preserve a 44pt target and action lock for each join decision."

print("Circle join-request target and layout checks passed.")
PY
