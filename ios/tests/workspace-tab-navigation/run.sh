#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
source_file="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
app_source="$repo_root/ios/Cosign/Sources/CosignApp.swift"
analytics_source="$repo_root/ios/Cosign/Sources/ProductAnalyticsService.swift"
ui_test_source="$repo_root/ios/Cosign/UITests/NativeOnboardingFlowUITests.swift"
public_campaign_detail_source="$repo_root/ios/Cosign/Sources/PublicCampaignDetailView.swift"
published_profile_source="$repo_root/ios/Cosign/Sources/PublishedProfileView.swift"
public_campaign_cards_source="$repo_root/ios/Cosign/Sources/PublicCampaignCardsService.swift"
xcrun swiftc -parse "$source_file" "$app_source" "$analytics_source" \
    "$public_campaign_detail_source" "$published_profile_source" \
    "$public_campaign_cards_source" "$ui_test_source"

python3 - "$source_file" "$app_source" "$analytics_source" \
    "$public_campaign_detail_source" "$published_profile_source" \
    "$public_campaign_cards_source" "$ui_test_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
app_source = Path(sys.argv[2]).read_text()
analytics_source = Path(sys.argv[3]).read_text()
public_campaign_detail = Path(sys.argv[4]).read_text()
published_profile = Path(sys.argv[5]).read_text()
public_campaign_cards = Path(sys.argv[6]).read_text()
ui_tests = Path(sys.argv[7]).read_text()
creator_start = source.index("struct CreatorDeskView: View {")
brand_start = source.index("struct BrandDeskView: View {", creator_start)
creator = source[creator_start:brand_start]
brand = source[brand_start:]

def declaration(block: str, marker: str) -> str:
    start = block.index(marker)
    opening = block.index("{", start)
    depth = 0
    for index in range(opening, len(block)):
        if block[index] == "{":
            depth += 1
        elif block[index] == "}":
            depth -= 1
            if depth == 0:
                return block[start:index + 1]
    raise AssertionError(f"Unclosed declaration: {marker}")

for name, block, destinations in (
    ("Creator", creator, ("board", "community", "deals", "training", "office")),
    ("Brand", brand, ("campaigns", "creators", "contracts", "inbox")),
):
    select = declaration(block, "private func selectWorkspaceTab(")
    root_setter = declaration(block, "private func setWorkspaceRoot(")
    tab_content = declaration(block, "private func workspaceTabContent(")
    root_body = declaration(block, "var body: some View")
    assert "let root = destination.flatMap { workspaceTab(for: $0) }" in select, name
    assert "setWorkspaceRoot(root, detailPath: [])" in select, name
    assert "path = [destination]" not in select and "path.append(destination)" not in select, name
    assert "selectedWorkspaceTab = destination" in root_setter and "path = detailPath" in root_setter, name
    assert "transaction.disablesAnimations = true" in root_setter, name
    root_tab_call = ("workspaceTabContent(selectedWorkspaceTab, usesWorkspaceDock: true)" if name == "Brand"
                     else "workspaceTabContent(selectedWorkspaceTab)")
    assert f"if let selectedWorkspaceTab {{\n                    {root_tab_call}" in block, name
    assert f"{root_tab_call}\n                        .transition(.identity)" in root_body, \
        f"{name} workspace root changes should not use a push-style insertion transition."
    assert "path.last ?? selectedWorkspaceTab" in declaration(block, "private var activeWorkspaceDestination"), name
    assert "?? selectedWorkspaceTab" in declaration(block, "private func isNavigationTabSelected("), name
    assert "switch destination" in tab_content, name
    for destination in destinations:
        assert f"case .{destination}:" in tab_content, f"{name} root missing {destination}"
    analytics = declaration(block, "private func recordAnalyticsPageView()")
    assert "switch activeWorkspaceDestination" in analytics, name

creator_stack_root = declaration(creator, "var body: some View")
assert "NavigationStack(path: $path) {\n            ZStack {\n                if let selectedWorkspaceTab {" in creator_stack_root, \
    "The Creator NavigationStack root host must stay stable while Desk and tab contents switch."
assert "NavigationStack(path: $path) {\n            Group {\n                if let selectedWorkspaceTab {" not in creator_stack_root, \
    "A Group must not hand NavigationStack a different root child type for every tab selection."
assert "-cosign.keepWorkspaceRootAnimationsForUITests" in app_source, \
    "The focused Simulator route must be able to preserve normal workspace-root animations."
assert 'ProcessInfo.processInfo.arguments.contains("-cosign.disableProductAnalyticsForUITests")' in analytics_source and \
       'guard !isDisabledForUITest else { return }' in analytics_source, \
    "The navigation-only Staging route must not create product-analytics writes."
root_switch_test = declaration(ui_tests, "func testStagingCreatorDeskToSocialRootTabSwitch()")
assert '"-cosign.keepWorkspaceRootAnimationsForUITests"' in root_switch_test and \
       '"-cosign.disableProductAnalyticsForUITests"' in root_switch_test and \
       '"Creator Social root immediately after Desk selection · \\(runTag)"' in root_switch_test and \
       'XCTAssertFalse(app.staticTexts["Cosign QA Creator"].exists' in root_switch_test and \
       'XCTAssertFalse(app.navigationBars["Community"].exists' in root_switch_test, \
    "The read-only Simulator route must exercise normal motion and confirm Social replaces Desk without a pushed page."

creator_routes = (
    ("private func routeToCreatorProgressIfReady(", "setWorkspaceRoot(.office, detailPath: rankPathReady ? [.rankPath] : [])"),
    ("private func routeToCreatorBoardIfReady(", "setWorkspaceRoot(.board, detailPath: pendingCreatorBoardCampaignID.map { [.campaign($0)] } ?? [])"),
    ("private func routeToCreatorCalendarIfReady(", "setWorkspaceRoot(.office, detailPath: [.dealWorkspace(dealID)])"),
    ("private func routeToPublicProfileIfReady(", "setWorkspaceRoot(nil, detailPath: [.publicProfile(handle)])"),
)
for marker, route in creator_routes:
    assert route in declaration(creator, marker), marker
assert "setWorkspaceRoot(.office, detailPath: [.calendar])" in declaration(
    creator, "private func routeToCreatorCalendarIfReady("
)
assert "setWorkspaceRoot(nil, detailPath: [.notifications(initialNotificationID: notificationID)])" in creator
assert "setWorkspaceRoot(nil, detailPath: [.notifications(initialNotificationID: notificationID)])" in brand
assert "setWorkspaceRoot(nil, detailPath: [.publicProfile(handle)])" in declaration(
    brand, "private func routeToPublicProfileIfReady("
)

creator_select = declaration(creator, "private func selectWorkspaceTab(")
brand_select = declaration(brand, "private func selectWorkspaceTab(")
assert "selectedWorkspaceTab != nil && path.isEmpty" in creator_select
assert "Task { await refresh() }" in creator_select
assert "selectedWorkspaceTab != nil && path.isEmpty" in brand_select
assert "Task { await refresh() }" in brand_select and "await refreshCreatorPreview()" in brand_select

creator_board_gate = declaration(creator, "private var boardReady:")
creator_deals_gate = declaration(creator, "private var dealsReady:")
creator_tabs = declaration(creator, "private var navigationBar: some View")
creator_tab_content = declaration(creator, "private func workspaceTabContent(")
assert "CosignBackend.marketplaceEnabled(.creatorBoard)" in creator_board_gate
assert "CosignBackend.marketplaceEnabled(.creatorDeals)" in creator_deals_gate
assert "enabled: boardReady" in creator_tabs and "if boardReady {" in creator_tabs
assert 'navItem("Board", icon: "board", disabled: true)' in creator_tabs
assert "enabled: dealsReady" in creator_tabs and "if dealsReady {" in creator_tabs
assert 'case .board:\n            screenWithNavigationDock(CreatorBoardView(' in creator_tab_content
assert "workspaceReady: Bool {\n        CosignBackend.marketplaceEnabled(.creatorDealBrief)" in creator

brand_campaign_gate = declaration(brand, "private var campaignManagementReady:")
brand_contract_gate = declaration(brand, "private var contractsReady:")
brand_tabs = declaration(brand, "private var navigationBar: some View")
brand_tab_content = declaration(brand, "private func workspaceTabContent(")
assert "CosignBackend.marketplaceEnabled(.brandCampaigns)" in brand_campaign_gate
assert "enabled: campaignManagementReady" in brand_tabs
assert "if campaignManagementReady {" in brand_tabs
assert 'navItem("Campaigns", icon: "campaigns", disabled: true)' in brand_tabs
assert "case .campaigns:\n            BrandCampaignsView(" in brand_tab_content
assert "if CosignBackend.isProduction { return CosignBackend.dealAgreementsEnabled }" in brand_contract_gate
assert 'return Self.flag("COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW") && campaignManagementReady && inboxReady' in brand_contract_gate
assert "enabled: contractsReady" in brand_tabs
assert "selectWorkspaceTab(.contracts)" in declaration(brand_tabs, "if contractsReady {")
assert '"Contracts", icon: "contracts", disabled: true' in brand_tabs
assert "case .contracts:\n            BrandContractsView(\n                workspaceID: workspaceID" in brand_tab_content
assert brand_tab_content.count("usesWorkspaceDock: usesWorkspaceDock") == 2, \
    "Brand Creators and Contracts must inherit the root dock when opened from the workspace tabs."
assert "usesWorkspaceDock: Bool = false" in brand_tab_content, \
    "Brand routes pushed separately must keep their own navigation."
for child_file in ("BrandCreatorDiscoveryView.swift", "BrandContractsView.swift"):
    child = Path(sys.argv[1]).with_name(child_file).read_text()
    dock = declaration(child, ".safeAreaInset(edge: .bottom, spacing: 0)")
    assert "if !usesWorkspaceDock {\n                navigationBar" in dock, child_file

assert "CosignBackend.marketplaceEnabled(.publicCampaignLink)" in source
assert 'Text("Browse campaigns")' in source and "showingCampaignBoard = true" in source
assert "case .campaign(let id, let version):" in app_source
assert "PublicCampaignDetailView(\n                campaignID: id, expectedPublishedVersion: version," in app_source
campaign_detail_body = declaration(public_campaign_detail, "var body: some View")
assert "if CosignBackend.marketplaceEnabled(.publicCampaignLink)" in campaign_detail_body
assert "Campaigns aren’t available in this build." in campaign_detail_body
assert "CosignBackend.marketplaceEnabled(.publicBrandCampaigns)" in public_campaign_cards
assert "PublicBrandCampaignCardsAvailability.previewReady" in published_profile

print("Creator and Brand marketplace roots, direct public campaign links, workspace-root navigation, analytics, and Desk refresh checks passed.")
PY
