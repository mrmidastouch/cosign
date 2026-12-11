#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
sources="$repo_root/ios/Cosign/Sources"
changed_sources="
$sources/CosignTheme.swift
$sources/CreatorBoardView.swift
$sources/CreatorDealsView.swift
$sources/CreatorTrainingView.swift
$sources/CreatorCommunityView.swift
$sources/CreatorRankPathView.swift
$sources/CreatorQuestListView.swift
$sources/RoleDeskViews.swift
$sources/ProfileEditorView.swift
$sources/BrandCampaignsView.swift
$sources/BrandContractsView.swift
$sources/BrandPrivateInboxView.swift
$sources/BrandCreatorDiscoveryView.swift
"
swift_compiler=$(xcrun --find swiftc)
# Intentional word splitting: every line in changed_sources is a Swift source path.
# shellcheck disable=SC2086
"$swift_compiler" -parse $changed_sources

python3 - "$sources" <<'PY'
from pathlib import Path
import sys

sources = Path(sys.argv[1])
theme = (sources / "CosignTheme.swift").read_text()

helper_start = theme.index("struct CosignWorkspacePageHeading: View {")
helper_end = theme.index("/// Onboarding wordmarks", helper_start)
heading = theme[helper_start:helper_end]
assert ".font(.system(.largeTitle, design: .rounded, weight: .bold))" in heading
assert ".tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -1.15)" in heading
assert "VStack(alignment: .leading, spacing: detail == nil ? 0 : 6)" in heading
assert ".font(detailFont)" in heading and ".fixedSize(horizontal: false, vertical: true)" in heading

aligned_routes = {
    "CreatorBoardView.swift": "resultsTitle",
    "CreatorDealsView.swift": "dealsIntro",
    "CreatorTrainingView.swift": "pageTitle",
    "CreatorCommunityView.swift": "Friends",
    "CreatorRankPathView.swift": "Rank path",
    "CreatorQuestListView.swift": "Progress",
    "RoleDeskViews.swift": "Wallet",
    "ProfileEditorView.swift": "Brand profile",
    "BrandCampaignsView.swift": "campaignHero",
    "BrandContractsView.swift": "contractsHero",
    "BrandPrivateInboxView.swift": "inboxIntro",
    "BrandCreatorDiscoveryView.swift": "Find creators",
}
for filename, route_marker in aligned_routes.items():
    source = (sources / filename).read_text()
    assert "CosignWorkspacePageHeading(" in source, f"{filename} is missing the shared heading."
    assert route_marker in source, f"{filename} no longer contains expected route marker {route_marker!r}."

# Page typography changes must not change the approved compact route header or dock.
assert "struct CosignWorkspaceRouteHeader<Actions: View>" in theme
route_header_start = theme.index("struct CosignWorkspaceRouteHeader<Actions: View>: View {")
route_header_end = theme.index("struct CosignWorkspacePageHeading: View {", route_header_start)
route_header = theme[route_header_start:route_header_end]
assert "if dynamicTypeSize.isAccessibilitySize" in route_header
assert ".lineLimit(2)" in route_header
assert ".frame(maxWidth: .infinity, alignment: .leading)" in route_header
assert ".frame(height: dynamicTypeSize.isAccessibilitySize ? 112 : 52)" in route_header
assert ".minimumScaleFactor(0.72)" in route_header, "Standard route headers must keep their existing compact one-line fit."
assert ".cosignWorkspaceHeaderSurface(isDark: isDark)" in theme
assert "CosignTheme.navigationGlassSurface" in theme
assert ".glassEffect(.clear.tint(dockTint).interactive(), in: Capsule())" in theme
assert "red: 243.0 / 255, green: 242.0 / 255, blue: 248.0 / 255" in theme

print("Native workspace page-heading checks passed.")
PY
