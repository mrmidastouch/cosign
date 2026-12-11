#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
accounts_source="$repo_root/ios/Cosign/Sources/CreatorProfileAccountsView.swift"
profile_source="$repo_root/ios/Cosign/Sources/PublishedProfileService.swift"
profile_view="$repo_root/ios/Cosign/Sources/PublishedProfileView.swift"
campaign_service="$repo_root/ios/Cosign/Sources/PublicCampaignCardsService.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$accounts_source" "$profile_source" "$profile_view" "$campaign_service"

python3 - "$accounts_source" "$profile_source" "$profile_view" "$campaign_service" <<'PY'
from pathlib import Path
import sys

accounts_path, profile_path, view_path, campaign_path = map(Path, sys.argv[1:])
accounts = accounts_path.read_text()
profile = profile_path.read_text()
view = view_path.read_text()
campaign = campaign_path.read_text()


def block(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed Swift block: {marker}")


# A missing additive RPC must reach PublishedProfileService's optional-content
# error handling. Returning [] here falsely represents an unavailable response
# as a successful profile with no featured accounts.
list_public = block(accounts, "static func listPublic(handle: String)")
assert '.rpc("list_public_creator_featured_accounts"' in list_public
assert ".execute().value" in list_public
assert "PGRST202" not in list_public
assert "return []" not in list_public
assert "catch" not in list_public

load_profile = block(profile, "static func load(handle: String)")
assert "featured = try await CreatorAccountSettingsService.listPublic(" in load_profile
assert "featuredAccountsUnavailable = false" in load_profile
assert "featuredAccountsUnavailable = true" in load_profile
assert "featuredAccountsUnavailable: featuredAccountsUnavailable" in load_profile

profile_content = block(view, "private func profileContent(_ profile: PublishedProfile)")
assert "&& !profile.featuredAccountsUnavailable" in profile_content, \
    "An unavailable accounts response must not look like a successful empty profile."
assert "else if profile.featuredAccountsUnavailable {\n                    featuredAccountsUnavailable" in profile_content
unavailable_view = block(view, "private var featuredAccountsUnavailable: some View")
assert "Verified account details couldn't load." in unavailable_view
assert 'Button("Retry")' not in unavailable_view  # The action is a custom Label button.
assert 'Label("Retry", systemImage: "arrow.clockwise")' in unavailable_view

# SH-002 remains a public-only, exact-handle reader. Campaigns are deliberately
# gated until the real published campaign and Board detail route are accepted.
assert 'case .brand:' in load_profile
assert '.from("brand_profile_details")' in load_profile
assert '"list_public_brand_campaign_cards"' in campaign
assert 'if case .brand = loaded.details,' in view
assert "PublicBrandCampaignCardsAvailability.previewReady" in view

print("Public profile RPC availability, retry presentation, and Brand route gates passed.")
PY
