#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-role-desk.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -parse \
  "$repo_root/ios/Cosign/Sources/CosignTheme.swift" \
  "$repo_root/ios/Cosign/Sources/RoleDeskViews.swift" \
  "$repo_root/ios/Cosign/Sources/CreatorBoardView.swift" \
  "$repo_root/ios/Cosign/Sources/CreatorDealsView.swift" \
  "$repo_root/ios/Cosign/Sources/CreatorTrainingView.swift" \
  "$repo_root/ios/Cosign/Sources/CreatorRankPathView.swift" \
  "$repo_root/ios/Cosign/Sources/BrandCampaignsView.swift" \
  "$repo_root/ios/Cosign/Sources/BrandCreatorDiscoveryView.swift" \
  "$repo_root/ios/Cosign/Sources/BrandContractsView.swift" \
  "$repo_root/ios/Cosign/Sources/BrandPrivateInboxView.swift" \
  "$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"

python3 - "$repo_root" "$test_dir/CreatorDeskPolicyTests.swift" <<'PY'
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
policy_test_path = Path(sys.argv[2])
theme = (root / "ios/Cosign/Sources/CosignTheme.swift").read_text()
role_desk = (root / "ios/Cosign/Sources/RoleDeskViews.swift").read_text()
notifications = (root / "ios/Cosign/Sources/InAppNotificationsView.swift").read_text()
profile_editor = (root / "ios/Cosign/Sources/ProfileEditorView.swift").read_text()
route_sources = {
    name: (root / f"ios/Cosign/Sources/{name}").read_text()
    for name in (
        "RoleDeskViews.swift",
        "CreatorBoardView.swift",
        "CreatorDealsView.swift",
        "CreatorTrainingView.swift",
        "CreatorRankPathView.swift",
        "BrandCampaignsView.swift",
        "BrandCreatorDiscoveryView.swift",
        "BrandContractsView.swift",
        "BrandPrivateInboxView.swift",
    )
}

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

surface = block(theme, "struct CosignFloatingNavigationSurfaceStyle")
fade = block(theme, "struct CosignWorkspaceDockContentFade")
assert "static let navigationMuted = Color(red: 107.0 / 255, green: 80.0 / 255, blue: 174.0 / 255)" in theme
assert "static let navigationGlassSurface = Color(red: 243.0 / 255, green: 242.0 / 255, blue: 248.0 / 255)" in theme
assert "static let navigationGlassActionSurface = Color(red: 245.0 / 255, green: 244.0 / 255, blue: 250.0 / 255)" in theme
assert "static let navigationDockSurface = Color(red: 243.0 / 255, green: 242.0 / 255, blue: 249.0 / 255)" in theme
assert "static let navigationGlassVeil = navigationDockSurface.opacity(0.90)" in theme
assert ".glassEffect(.clear.tint(dockTint).interactive(), in: Capsule())" in surface
assert "GlassEffectContainer(" not in surface
assert "Color.white.opacity(0.12)" in surface
assert "CosignTheme.navigationGlassVeil" in surface
assert "CosignTheme.lavenderWash.opacity(0.42)" in surface
assert "Color.white.opacity(isDark ? 0.10 : 0.07)" in surface
assert "CosignTheme.purple.opacity(isDark ? 0.10 : 0.015)" in surface
assert "else if #available(iOS 26.0, *)" in surface
assert ".fill(.ultraThinMaterial)" in surface
assert "if reduceTransparency" in surface
assert "private func dockSurface<Content: View>" in surface
assert "dynamicTypeSize >= .xxLarge ? 120 : 88" in fade
assert "canvas.opacity(0.58), location: 0" in fade
assert "canvas.opacity(0.94), location: 0.24" in fade
assert "color: canvas, location: 0.48" in fade
assert "color: canvas, location: 1" in fade

role_surface = block(role_desk, "private extension View")
assert "cosignFloatingNavigationSurface(isDark: isDark)" in role_surface

tab = block(role_desk, "struct CosignWorkspaceNavigationTab")
assert 'CosignNavigationGlyph(' in tab
assert 'var glassNamespace: Namespace.ID? = nil' not in tab
assert '.glassEffectID(' not in tab
assert '.animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: selected)' in tab, \
    "Root selection changes should preserve the selected-tab indicator animation hook."
assert "accessibilityLabel(title)" in tab
assert '.accessibilityValue(lockedTraining' in tab
assert 'selected ? "Selected, locked" : "Unavailable, locked"' in tab
assert "accessibilityAddTraits(selected ? .isSelected : [])" in tab
assert "private var selectedTitleColor: Color { isDark ? CosignTheme.darkCanvas : .white }" in tab
assert "isDark ? CosignTheme.darkNavigationMuted : CosignTheme.navigationMuted" in tab
assert "private var navigationForegroundOpacity: Double { disabled ? 0.72 : 1 }" in tab
assert ".foregroundStyle(tabForeground.opacity(navigationForegroundOpacity))" in tab
assert "color: tabForeground.opacity(navigationForegroundOpacity)" in tab
assert "tint: tabForeground.opacity(navigationForegroundOpacity)" in tab
assert 'unavailableReason ?? "This section isn’t available yet."' in tab
assert "Unavailable in this preview." not in tab
assert ".frame(minWidth: 44, maxWidth: .infinity, minHeight: accessibilityGrid ? 82 : 62," in tab
assert "alignment: .center)" in tab
compact = block(tab, "private var compactTitle")
for compact_label in ('case "Campaigns": "Campaign"', 'case "Creators": "Creator"', 'case "Contracts": "Contract"'):
    assert compact_label in compact, f"Compact dock labels should keep destinations recognizable: {compact_label}"
active_surface = block(tab, "private var selectedSurface")
assert "CosignTheme.selectionAccent(isDark: isDark)" in active_surface
assert ".glassEffect(" not in active_surface
assert "Color.white.opacity(isDark ? 0.54 : 0.38)" in active_surface
assert ".overlay(selectionShape.fill(selectionGloss))" not in active_surface
assert "private var selectionGloss" not in tab

header_surface = block(theme, "struct CosignWorkspaceHeaderSurfaceStyle")
assert "accessibilityReduceTransparency" in header_surface
assert "shape.glassEffect(.clear.tint(tint).interactive(), in: shape)" in header_surface
assert "Color.white.opacity(0.10)" in header_surface
assert "CosignTheme.navigationGlassHeaderVeil" in header_surface
assert "shape.fill(.ultraThinMaterial)" in header_surface
assert "if reduceTransparency" in header_surface
header_control = block(theme, "struct CosignWorkspaceHeaderControlStyle")
assert ".frame(width: 44, height: 44)" in header_control
header_actions = block(theme, "struct CosignWorkspaceHeaderActionsSurfaceStyle")
assert "shape.glassEffect(.clear.tint(tint), in: shape)" in header_actions
assert "opacity(isDark ? 0.08 : 0.045)" in header_actions
assert "CosignTheme.navigationGlassActionSurface.opacity(isDark ? 1 : 0.40)" in header_actions
assert "accessibilityReduceTransparency" in header_actions

creator_desk = block(role_desk, "struct CreatorDeskView")
brand_desk = block(role_desk, "struct BrandDeskView")
creator_root_update = block(creator_desk, "private func setWorkspaceRoot")
brand_root_update = block(brand_desk, "private func setWorkspaceRoot")
creator_body = block(creator_desk, "var body: some View")
brand_body = block(brand_desk, "var body: some View")
creator_accessibility_navigation_item = block(
    creator_desk, "private func accessibilityNavigationItem(_ title: String"
)
assert '.accessibilityIdentifier("creator-destination-\\(title.lowercased())")' in \
    creator_accessibility_navigation_item, \
    "Enabled Creator destination buttons must retain stable identifiers in the accessibility-grid dock."
creator_header = block(creator_desk, "private func workspaceHeader(title: String)")
brand_header = block(brand_desk, "private func workspaceHeader(title: String)")
for workspace_header in (creator_header, brand_header):
    assert "CosignWorkspaceRouteHeader(" in workspace_header
    assert "headerActions" in workspace_header
for role_body, root_update, label in (
    (creator_body, creator_root_update, "Creator"),
    (brand_body, brand_root_update, "Brand"),
):
    assert role_body.count(".transition(.identity)") == 2, \
        f"{label} Desk and selected dock roots must swap without a push transition."
    assert "transaction.disablesAnimations = true" in root_update, \
        f"{label} dock root changes must suppress the NavigationStack transaction animation."
    assert ".navigationDestination(for: Destination.self)" in role_body, \
        f"{label} pushed detail routes must remain registered on the NavigationStack."
route_header = block(theme, "struct CosignWorkspaceRouteHeader")
assert ".cosignWorkspaceHeaderSurface(isDark: isDark)" in route_header
assert "Text(title)" in route_header
assert ".minimumScaleFactor(0.72)" in route_header
assert "geometry.size.width - 22 - wordmarkWidth - actionsWidth - 12" in route_header
assert "let stacksRouteTitle = narrow || dynamicTypeSize.isAccessibilitySize" in route_header and \
       "private var isNarrow" in route_header and \
       "measuredWidth > 0 && measuredWidth < 300" in route_header and \
       ".preference(\n                key: CosignRouteHeaderWidthPreferenceKey.self" in route_header and \
       ".onPreferenceChange(CosignRouteHeaderWidthPreferenceKey.self)" in route_header and \
       ".frame(height: dynamicTypeSize.isAccessibilitySize ? 144 : isNarrow ? 84 : 52)" in route_header and \
       ".fixedSize(horizontal: false, vertical: true)" in route_header, \
    "Compact phones and accessibility text sizes must get a full-width, wrapping workspace route title."
assert "static let workspaceContentMaxWidth: CGFloat = 620" in theme
for route_name in (
    "BrandCampaignsView.swift",
    "BrandCreatorDiscoveryView.swift",
    "BrandContractsView.swift",
    "BrandPrivateInboxView.swift",
):
    route = route_sources[route_name]
    assert "CosignTheme.workspaceContentMaxWidth" in route, f"Workspace width token missing from {route_name}"
    assert "CosignTheme.mobileContentInset" in route, f"Workspace gutter token missing from {route_name}"
for route_name in ("BrandCampaignsView.swift", "BrandCreatorDiscoveryView.swift",
                   "BrandContractsView.swift", "BrandPrivateInboxView.swift"):
    route = route_sources[route_name]
    assert "CosignWorkspacePageHeading(" in route, \
        f"Workspace page title must use the shared heading style in {route_name}"
    assert "@Environment(\\.cosignWorkspaceHeaderIsPresented)" in route, \
        f"{route_name} should know when its parent presents the shared route header."
    assert "if !workspaceHeaderIsPresented" in route, \
        f"{route_name} should hide its duplicate local header/title when embedded."
brand_profile = block(profile_editor, "struct BrandProfileEditorView")
assert "@Environment(\\.cosignWorkspaceHeaderIsPresented)" in brand_profile
assert "if !workspaceHeaderIsPresented" in brand_profile
creator_header_actions = block(creator_desk, "private var headerActionButtons")
brand_header_actions = block(brand_desk, "private var headerActionButtons")
for actions in (creator_header_actions, brand_header_actions):
    assert 'Image(systemName: "person.fill")' in actions
    assert ".cosignWorkspaceHeaderControl()" in actions
    assert ".cosignWorkspaceHeaderActionsSurface(isDark: dark)" in actions
assert "case .board: \"Board\"" in creator_desk
assert "case .campaigns: \"Campaigns\"" in brand_desk
bell = block(notifications, "struct InAppNotificationBellLink")
assert ".offset(x: -3, y: 3)" in bell
assert ".frame(minWidth: 17, minHeight: 17)" in bell

assert "rimGradient" not in surface
assert "sheen" not in surface

glyphs = block(role_desk, "struct CosignNavigationGlyph")
for purpose in ("board", "community", "creators", "deals", "training", "office"):
    assert f'case "{purpose}"' in glyphs or f'case "{purpose}",' in glyphs

assert 'accessibilityLabel("Creator destinations")' in role_desk
assert 'accessibilityLabel("Brand destinations")' in role_desk
assert "glassNamespace: navigationGlassNamespace" not in role_desk
assert "@Namespace private var navigationGlassNamespace" not in role_desk

creator_masthead = block(creator_desk, "private var dashboardMasthead")
creator_name_heading = block(creator_desk, "private var creatorNameHeading")
creator_focus = block(creator_desk, "private func nextWorkCard")
creator_status = block(creator_desk, "private func dealStatusLabel(_ stage: CosignDealStage)")
creator_empty = block(creator_desk, "private var findWorkCard")
creator_campaign_card = block(creator_desk, "private func campaignCard(_ campaign: PublicCampaignCard)")
creator_office = block(role_desk, "private struct CreatorOfficeView")
brand_hero = block(brand_desk, "private var brandHomeHero")
brand_campaigns = block(brand_desk, "private var campaignWorkflow")
brand_campaign_mix = block(brand_desk, "private var campaignMixCard: some View")
brand_campaign_card = block(brand_desk, "private func campaignCard(_ campaign: BrandCampaignSummary, priority: Bool)")
brand_section_heading = block(brand_desk, "private func sectionHeading(")
brand_campaign_action = block(brand_desk, "private func campaignActionLabel(")
brand_creators = block(brand_desk, "private var creatorsSection")
brand_creator_preview = block(brand_desk, "@ViewBuilder private var creatorPreview: some View")

assert "private var navigationDockInset: some View" in creator_desk
assert "private func screenWithNavigationDock<Content: View>" in creator_desk
assert "CosignWorkspaceDockContentFade(isDark: dark, dynamicTypeSize: dynamicTypeSize)" in creator_desk
assert ".safeAreaInset(edge: .top, spacing: 0)" in creator_desk
assert "workspaceHeader(title: workspacePageTitle)" in creator_desk
assert ".environment(\\.cosignWorkspaceHeaderIsPresented, true)" in creator_desk
assert creator_desk.count("screenWithNavigationDock(") >= 9
assert creator_desk.count(".safeAreaInset(edge: .bottom, spacing: 0)") >= 1
assert ".safeAreaInset(edge: .top, spacing: 0)" in brand_desk
assert "workspaceHeader(title: workspacePageTitle)" in brand_desk
assert ".environment(\\.cosignWorkspaceHeaderIsPresented, true)" in brand_desk
assert brand_desk.count("screenWithRouteHeader(") >= 5 and \
       "case .campaigns, .creators, .contracts, .inbox:" in brand_desk, \
    "Brand workspace routes should use the shared pinned route header."
assert "private func screenWithRouteHeader<Content: View>" in brand_desk
assert "coversTopScrollContent: true" in brand_desk
assert "if dynamicTypeSize.isAccessibilitySize" in brand_campaign_mix and \
       "CampaignMixRing(segments: campaignMixSegments, dark: dark)" in brand_campaign_mix and \
       "VStack(spacing: 16)" in brand_campaign_mix and \
       "HStack(spacing: 18)" in brand_campaign_mix, \
    "Brand campaign-mix ring and legend should stack at accessibility sizes and retain the compact chart row otherwise."
assert '.padding(.horizontal, CosignTheme.mobileContentInset)' in brand_desk
assert 'CosignTheme.workspaceContentMaxWidth' in brand_desk
assert "CosignWorkspaceDockContentFade(isDark: dark, dynamicTypeSize: dynamicTypeSize)" in brand_desk

assert "CREATOR DESK" not in creator_masthead
assert 'CreatorDeskDashboardPolicy.activeDealCountLabel(openDeals.count)' in creator_desk
assert 'CreatorDeskDashboardPolicy.shouldShowCampaign(' in creator_desk
assert 'publishedVersion: $0.published_version' in creator_desk
assert 'CreatorCampaignApplicationStatus' in creator_desk
assert 'CampaignApplicationService.applicationStatuses(' in creator_desk
assert 'expectedOwnerID: ownerID' in creator_desk
assert 'campaignsToBrowse.prefix(3)' in creator_desk
assert 'No other campaigns to explore' in creator_desk
assert '.frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)' in creator_office
assert '.padding(.horizontal, CosignTheme.mobileContentInset)' in creator_office
assert 'CosignWorkspacePageHeading(title: "Office"' in creator_office
assert 'Text("YOUR WORK")' not in creator_empty
assert 'Text("No active deals")' in creator_empty
assert '.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)' in creator_name_heading and \
       '.minimumScaleFactor(0.76)' in creator_name_heading and \
       '.fixedSize(horizontal: false, vertical: true)' in creator_name_heading, \
    'Creator Desk names must wrap without a line cap at accessibility sizes and keep the compact one-line baseline.'
assert 'Rectangle()' not in creator_focus
creator_status_accessibility = block(creator_status, "if dynamicTypeSize.isAccessibilitySize {")
creator_status_standard = block(creator_status, "else {")
assert "Text(stageLabel(stage))" in creator_status_accessibility and \
       "Capsule()" not in creator_status_accessibility and \
       ".background(" not in creator_status_accessibility and \
       "Capsule()" in creator_status_standard, \
    "Creator Desk hero status should drop its pill at accessibility sizes while keeping the compact standard capsule."
assert 'if dynamicTypeSize.isAccessibilitySize {' in creator_campaign_card and \
       'Text(campaign.brand_display_name)' in creator_campaign_card and \
       '.fixedSize(horizontal: false, vertical: true)' in creator_campaign_card, \
    'Creator Desk campaign brand/type metadata must stack and wrap at accessibility sizes.'
assert '.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)' in creator_campaign_card and \
       '.fixedSize(horizontal: false, vertical: true)' in creator_campaign_card, \
    'Creator Desk campaign deliverables must expand beyond the compact two-line preview at accessibility sizes.'
assert "BRAND DESK" not in brand_hero
assert 'if dynamicTypeSize.isAccessibilitySize {' in brand_campaign_card and \
       'Text(typeLabel(campaign.campaign_type))' in brand_campaign_card and \
       'Text(stateLabel(campaign.campaign_state))' in brand_campaign_card and \
       '.fixedSize(horizontal: false, vertical: true)' in brand_campaign_card and \
       '} else {\n                HStack {' in brand_campaign_card, \
    'Brand Desk campaign type/state must stack and wrap at accessibility sizes while preserving the compact standard row.'
assert "ViewThatFits(in: .horizontal)" in brand_section_heading and \
       '.fixedSize(horizontal: true, vertical: false)' in brand_section_heading and \
       'VStack(alignment: .leading, spacing: 2)' in brand_section_heading and \
       'sectionHeadingAction(trailing, fullWidth: true)' in brand_section_heading, \
    'Brand Desk section titles and purple actions must stack when the compact heading row does not fit.'
assert 'deskInformationCard(isDark: dark)' in brand_campaign_card and \
       '.foregroundStyle(CosignTheme.purple)' in brand_campaign_action and \
       '.background(CosignTheme.purple' not in brand_campaign_card, \
    'Brand Desk campaign cards should keep a neutral surface and use purple only for their action label.'
assert re.search(r'detail:\s*campaignManagementReady\s*\?\s*""', brand_campaigns)
assert "Your drafts and published campaigns will appear here." not in brand_campaigns
assert "View drafts and past campaigns in Campaigns." not in brand_campaigns
assert 'sectionHeading("Creators", trailing: creatorsReady ? "Explore all" : nil)' in brand_creators
assert "Explore more Creators" not in brand_desk
assert "No published Creator profiles" in brand_creator_preview
assert 'visibleCampaigns.filter { $0.campaign_type == .tiktokShop }.count' in brand_desk
assert 'visibleCampaigns.filter { $0.campaign_type == .ugc }.count' in brand_desk
assert 'visibleCampaigns.filter { $0.campaign_type == .metaAds }.count' in brand_desk
assert 'BrandCampaignSummariesService.list(' in brand_desk
assert 'workspaceID: requestWorkspaceID, ownerID: requestOwnerID, limit: 20' in brand_desk
assert 'loadedCampaignWorkspaceID = requestWorkspaceID' in brand_desk
assert 'loadedCampaignWorkspaceID = nil' in brand_desk
brand_snapshot = block(brand_desk, 'private var hasCurrentCampaignSnapshot')
assert 'loadedWorkspaceID: loadedCampaignWorkspaceID' in brand_snapshot
assert 'requestedWorkspaceID: workspaceID' in brand_snapshot
brand_body = block(brand_desk, 'var body: some View')
assert 'if loading && !hasCurrentCampaignSnapshot' in brand_body
assert 'else if failed && !hasCurrentCampaignSnapshot' in brand_body
assert 'hasConfirmedSnapshot: hasCurrentCampaignSnapshot' in brand_body
brand_refresh = block(brand_desk, 'private func refresh() async')
assert 'let requestWorkspaceID = workspaceID' in brand_refresh
assert 'if !BrandDeskCampaignRefreshPolicy.snapshotMatchesWorkspace(' in brand_refresh
assert 'campaigns = []' in brand_refresh
assert 'workspaceID: requestWorkspaceID' in brand_refresh
assert 'campaignRefreshFailure.padding(.top, 16)' in brand_desk
assert 'Refreshing campaign overview…' in brand_desk
assert 'CreatorDealsService.list(' in creator_desk
assert 'limit: 20, expectedOwnerID: ownerID' in creator_desk
assert 'PublicCampaignCardsService.list(limit: 20)' in creator_desk
for route in ("board", "community", "deals", "office"):
    assert f"selectWorkspaceTab(.{route})" in creator_desk, f"Creator dock route is missing: {route}"
assert "case .training:" in creator_desk and "CreatorTrainingView()" in creator_desk, \
    "The locked Training destination should retain its explanatory route."
for route in ("campaigns", "creators", "contracts", "inbox"):
    assert f"selectWorkspaceTab(.{route})" in brand_desk, f"Brand dock route is missing: {route}"
assert 'DeskDiscordSupportCard' not in role_desk
policy = block(role_desk, "enum CreatorDeskDashboardPolicy")
brand_policy = block(role_desk, "enum BrandDeskCampaignRefreshPolicy")
policy_test_path.write_text("""import Foundation

""" + policy + """

""" + brand_policy + """

@main enum CreatorDeskDashboardPolicyTests {
    static func main() {
        precondition(CreatorDeskDashboardPolicy.activeDealCountLabel(1) == "1 active deal")
        precondition(CreatorDeskDashboardPolicy.activeDealCountLabel(2) == "2 active deals")
        precondition(CreatorDeskDashboardPolicy.shouldShowRefreshWarning(for: ["loaded"], didFail: true))
        precondition(!CreatorDeskDashboardPolicy.shouldShowRefreshWarning(for: ["loaded"], didFail: false))
        precondition(!CreatorDeskDashboardPolicy.shouldShowRefreshWarning(for: [String](), didFail: true))
        let active = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let other = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let activeVersion = CreatorDeskDashboardPolicy.CampaignVersion(campaignID: active, version: 1)
        let appliedVersion = CreatorDeskDashboardPolicy.CampaignVersion(campaignID: active, version: 2)
        precondition(!CreatorDeskDashboardPolicy.shouldShowCampaign(
            campaignID: active, publishedVersion: 1,
            appliedVersions: [], activeDealVersions: [activeVersion]
        ))
        precondition(!CreatorDeskDashboardPolicy.shouldShowCampaign(
            campaignID: active, publishedVersion: 2,
            appliedVersions: [appliedVersion], activeDealVersions: []
        ), "An application hides only the exact published version.")
        precondition(CreatorDeskDashboardPolicy.shouldShowCampaign(
            campaignID: active, publishedVersion: 3,
            appliedVersions: [appliedVersion], activeDealVersions: [activeVersion]
        ), "A newly published version can be explored while earlier-version work is active.")
        precondition(CreatorDeskDashboardPolicy.shouldShowCampaign(
            campaignID: other, publishedVersion: 1,
            appliedVersions: [appliedVersion], activeDealVersions: [activeVersion]
        ))
        precondition(BrandDeskCampaignRefreshPolicy.shouldRetainLastConfirmedSnapshot(
            hasConfirmedSnapshot: true,
            workspaceWasVerified: true,
            errorCode: nil,
            authenticationFailed: false
        ), "A transient summary read failure should retain a confirmed snapshot after workspace verification.")
        precondition(!BrandDeskCampaignRefreshPolicy.shouldRetainLastConfirmedSnapshot(
            hasConfirmedSnapshot: true,
            workspaceWasVerified: true,
            errorCode: "42501",
            authenticationFailed: false
        ), "Revoked workspace access must clear cached campaign summaries.")
        precondition(!BrandDeskCampaignRefreshPolicy.shouldRetainLastConfirmedSnapshot(
            hasConfirmedSnapshot: true,
            workspaceWasVerified: true,
            errorCode: "PGRST301",
            authenticationFailed: false
        ), "An invalid session must clear cached campaign summaries.")
        precondition(!BrandDeskCampaignRefreshPolicy.shouldRetainLastConfirmedSnapshot(
            hasConfirmedSnapshot: true,
            workspaceWasVerified: true,
            errorCode: nil,
            authenticationFailed: true
        ), "An authentication failure must clear cached campaign summaries.")
        precondition(!BrandDeskCampaignRefreshPolicy.shouldRetainLastConfirmedSnapshot(
            hasConfirmedSnapshot: true,
            workspaceWasVerified: false,
            errorCode: nil,
            authenticationFailed: false
        ), "Unverified workspace state must not expose cached campaign summaries.")
        precondition(BrandDeskCampaignRefreshPolicy.shouldShowRefreshWarning(
            hasConfirmedSnapshot: true, didFail: true
        ), "A failed refresh should label even a confirmed empty overview as stale.")
        precondition(!BrandDeskCampaignRefreshPolicy.shouldShowRefreshWarning(
            hasConfirmedSnapshot: false, didFail: true
        ))
        precondition(BrandDeskCampaignRefreshPolicy.snapshotMatchesWorkspace(
            loadedWorkspaceID: active, requestedWorkspaceID: active
        ))
        precondition(!BrandDeskCampaignRefreshPolicy.snapshotMatchesWorkspace(
            loadedWorkspaceID: active, requestedWorkspaceID: other
        ), "A previous workspace snapshot must not be treated as current.")
        precondition(!BrandDeskCampaignRefreshPolicy.snapshotMatchesWorkspace(
            loadedWorkspaceID: nil, requestedWorkspaceID: active
        ), "An unconfirmed snapshot must not be shown as current.")
    }
}
""")
print("Role desk presentation and Liquid Glass source checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -parse-as-library \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorDeskPolicyTests.swift" \
  -o "$test_dir/creator-desk-policy-tests"
"$test_dir/creator-desk-policy-tests"
