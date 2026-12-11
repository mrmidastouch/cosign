#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/CreatorFriendConversationView.swift"

xcrun swiftc -frontend -parse "$source"
python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("private func friendProfileLink(_ thread: CreatorFriendThread)")
end = source.index("private func friendIdentity(_ thread: CreatorFriendThread)", start)
link = source[start:end]

assert "CreatorFriendProfileView(profileID: thread.profile_id)" in link, \
    "Keep the header link pointed at the existing Creator profile destination."
assert ".frame(minHeight: 44, alignment: .leading)" in link, \
    "The profile link must provide at least a 44pt vertical hit target."
assert ".contentShape(Rectangle())" in link, \
    "Make the full identity-and-chevron label tappable."
assert '.accessibilityIdentifier("creator.friend-messages.profile-link")' in link, \
    "Keep the profile link's stable UI-test identifier."
assert '.accessibilityLabel("View \\(thread.display_name)’s profile")' in link, \
    "Keep the profile link's identity-specific VoiceOver label."
assert '.accessibilityHint("Opens this Creator’s profile and friendship settings.")' in link, \
    "Keep the profile link's destination hint."

identity_start = source.index("private func friendIdentity(_ thread: CreatorFriendThread)")
identity_end = source.index("private var privacyMark", identity_start)
identity = source[identity_start:identity_end]
assert "size: 42" in identity and ".fixedSize(horizontal: false, vertical: true)" in identity, \
    "Preserve the current avatar and wrapping identity content while giving its link a 44pt minimum."
print("Creator friend conversation header target checks passed.")
PY
