#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
profile="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
community="$repo_root/ios/Cosign/Sources/CreatorCommunityView.swift"
conversation="$repo_root/ios/Cosign/Sources/DealConversationView.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$profile" "$community" "$conversation"

python3 - "$profile" "$community" "$conversation" <<'PY'
from pathlib import Path
import sys

profile = Path(sys.argv[1]).read_text()
community = Path(sys.argv[2]).read_text()
conversation = Path(sys.argv[3]).read_text()

def blocks(source: str, marker: str) -> list[str]:
    result = []
    offset = 0
    while True:
        start = source.find(marker, offset)
        if start < 0:
            return result
        opening = source.index("{", start)
        depth = 0
        for index in range(opening, len(source)):
            if source[index] == "{":
                depth += 1
            elif source[index] == "}":
                depth -= 1
                if depth == 0:
                    result.append(source[start:index + 1])
                    offset = index + 1
                    break
        else:
            raise AssertionError(f"Unclosed Swift block: {marker}")

profile_surfaces = blocks(profile, "private func profileCardSurface(cornerRadius: CGFloat)")
assert len(profile_surfaces) == 2, "Creator and Brand profile editors should share the same surface policy."
community_surfaces = [
    *blocks(community, "private struct CreatorCommunitySurface: ViewModifier"),
    *blocks(community, "private struct CreatorCommunityInsetSurface: ViewModifier"),
]
assert len(community_surfaces) == 2, "Expected the main and inset Community content surfaces."
community_inset = blocks(community, "private struct CreatorCommunityInsetSurface: ViewModifier")[0]
assert "CosignTheme.lavenderWash" not in community_inset, \
    "Community inset plates should not reintroduce a separate gradient tint."

for name, surface in [
    *(("Profile editor", item) for item in profile_surfaces),
    *(("Community", item) for item in community_surfaces),
]:
    assert "CosignTheme.contentGlassWash" in surface, \
        f"{name} light plates should use the shared lilac content fill."
    assert "CosignTheme.darkAppearanceAccent.opacity" in surface, f"{name} dark plates should retain a lilac tint."
    assert ".glassEffect(" not in surface, f"{name} content plates should not borrow navigation glass."
    assert ".ultraThinMaterial" not in surface, f"{name} content plates should avoid system gray material."
    assert ".regularMaterial" not in surface and ".thinMaterial" not in surface, \
        f"{name} content plates should keep authored surface colors."

assert ".glassEffect(" not in conversation and ".ultraThinMaterial" not in conversation, \
    "Deal Conversation should remain on explicit surfaces without platform material plates."
assert "CosignTheme.contentGlassWash" in conversation, \
    "Deal Conversation light content should use the shared lilac palette."

print("Profile, Community, and Deal Conversation content-plate checks passed.")
PY
