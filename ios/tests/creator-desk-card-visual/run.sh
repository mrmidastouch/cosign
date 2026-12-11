#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
python3 - "$repo_root" <<'PY'
from pathlib import Path
import sys

root = Path(sys.argv[1])
desk = (root / "ios/Cosign/Sources/RoleDeskViews.swift").read_text()
ui_tests = (root / "ios/Cosign/UITests/NativeOnboardingFlowUITests.swift").read_text()
launcher = (root / "ios/scripts/test-staging-auth-ui.sh").read_text()

guard = desk[desk.index("private var shouldMaterializeDueSoonReminders:"):]
guard = guard[:guard.index("\n    private var dark:")]
assert "#if DEBUG" in guard and "#else\n        true\n#endif" in guard
assert '"-cosign.disableCreatorReminderMaterializationForUITests"' in guard
refresh = desk[desk.index("private func refresh() async {"):]
refresh = refresh[:refresh.index("private func acceptsRefresh(")]
assert "if shouldMaterializeDueSoonReminders" in refresh
assert "CreatorCampaignCalendarService.materializeDueSoonReminders(" in refresh

for test_name in (
    "testStagingCreatorDeskCardStandardSizeVisualCheck",
    "testStagingCreatorDeskCardAccessibilitySizeVisualCheck",
):
    assert f"func {test_name}() throws" in ui_tests
assert "-cosign.disableProductAnalyticsForUITests" in ui_tests
assert "-cosign.disableCreatorReminderMaterializationForUITests" in ui_tests
assert "creator-destination-desk" in ui_tests
assert "deskDestination.isHittable" in ui_tests
assert "Creator Desk work card after scroll" in ui_tests
assert "after scrolling to campaigns" in ui_tests
assert "dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15)" in ui_tests
assert 'let dismissalLabels = ["Not Now", "Never for This App", "Never"]' in ui_tests
assert '"Save"' not in ui_tests[
    ui_tests.index("private func dismissSystemSavePasswordPromptIfPresent("):
    ui_tests.index("private func signInFriendDeliveryCreator(")
], "The password prompt handler must never store credentials in Keychain."
creator_desk = desk[desk.index("struct CreatorDeskView: View"):]
scroll_start = creator_desk.index("private var creatorDeskScrollContent: some View {")
desk_scroll = creator_desk[
    scroll_start:creator_desk.index("private var creatorDeskRoot: some View", scroll_start)
]
assert ".refreshable { await refresh() }" in desk_scroll
creator_root_start = creator_desk.index("private var creatorDeskRoot: some View {")
creator_root = creator_desk[
    creator_root_start:creator_desk.index("var body: some View", creator_root_start)
]
assert creator_root.count(".safeAreaInset(edge: .bottom, spacing: 0)") == 2
assert "if dynamicTypeSize.isAccessibilitySize" in creator_root
assert "creatorDeskScrollContent\n                    .safeAreaInset" in creator_root
assert "} else {\n            ZStack" in creator_root
assert "creatorDeskDock\n            }" in creator_root, \
    "Accessibility text uses a ScrollView-attached dock; regular text retains the original root inset."
assert "creator-desk-next-work-title" in desk
assert "creator-desk-next-work-brand" in desk
assert "creator-desk-no-active-deals-title" in desk
assert '"creator-desk-campaign-\\(campaign.campaign_id.uuidString.lowercased())"' in desk
assert "creator-desk-card-standard" in launcher
assert "creator-desk-card-accessibility" in launcher
assert "COSIGN_ENABLE_BOARD_PREVIEW=YES" in launcher
assert "COSIGN_STAGING_QA_PROFILE_ONLY=YES" in launcher
print("Creator Desk card visual routes and read-only reminder guard passed.")
PY

sh -n "$repo_root/ios/scripts/test-staging-auth-ui.sh"
