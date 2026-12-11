#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-progression-ui.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

rank_view="$repo_root/ios/Cosign/Sources/CreatorRankPathView.swift"
quest_view="$repo_root/ios/Cosign/Sources/CreatorQuestListView.swift"
role_desk_view="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
progression_service="$repo_root/ios/Cosign/Sources/CreatorProgressionService.swift"
quest_service="$repo_root/ios/Cosign/Sources/CreatorQuestService.swift"
ui_test_source="$repo_root/ios/Cosign/UITests/NativeOnboardingFlowUITests.swift"
display_source="$test_dir/CreatorProgressDisplay.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$rank_view" "$quest_view" "$role_desk_view" "$progression_service" "$quest_service" "$ui_test_source"

python3 - "$rank_view" "$quest_view" "$role_desk_view" "$progression_service" "$quest_service" "$display_source" "$ui_test_source" <<'PY'
from pathlib import Path
import sys

rank_path, quest_path, role_desk_path, progression_service_path, quest_service_path, display_path, ui_test_path = map(Path, sys.argv[1:])
rank = rank_path.read_text()
quest = quest_path.read_text()
role_desk = role_desk_path.read_text()
progression_service = progression_service_path.read_text()
quest_service = quest_service_path.read_text()
ui_test = ui_test_path.read_text()

def swift_block(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

display_path.write_text(
    "import Foundation\n\n"
    + swift_block(quest, "enum CreatorProgressDisplay {")
    + "\n\n"
    + swift_block(progression_service, "enum CreatorTimeZoneSavePolicy {")
    + "\n\n"
    + swift_block(quest_service, "enum CreatorQuestServiceOwnerPolicy {")
    + "\n"
)

for text in (
    "if isLoading {",
    "} else if failed {",
    "loadGeneration += 1",
    "guard !Task.isCancelled, request == loadGeneration else { return }",
    "let result = try await CreatorRankPathService.load(accessToken: session.accessToken)",
    "snapshot = result",
    "@State private var refreshFailed = false",
    "var hasLoadedSnapshot = snapshot != nil",
    "isLoading = !hasLoadedSnapshot",
    "if hasLoadedSnapshot {\n                refreshFailed = true\n            } else {\n                snapshot = nil\n                failed = true\n            }",
    ".refreshable { await load() }",
    "if refreshFailed {\n                            refreshFailureNotice\n                        }",
    'Text("Your last loaded balance and ranks are still shown.")',
    'accessibilityIdentifier("creator.rank-path.refresh-error")',
    'accessibilityIdentifier("creator.rank-path.refresh-retry")',
    'title: "Rank progress couldn’t load."',
    'detail: loadedOwnerID == nil',
    '"Sign in to view rank progress."',
    '"Check your connection."',
    'Text(nextRank == nil ? "Highest configured rank" : "Credits to next rank")',
    'Button("Try again")',
    "snapshot = nil",
    'Text("No rank milestones are configured.")',
    "if !snapshot.rank_path.isEmpty",
):
    assert text in rank, f"Missing rank-path state/server contract: {text}"

rank_status = swift_block(rank, "@ViewBuilder private func rankStatus(")
assert 'if status != "Earned"' in rank_status and \
       '.foregroundStyle(isCurrent ? accent : muted)' in rank_status and \
       'isCurrent ? accent.opacity(dark ? 0.14 : 0.08) : .clear' in rank_status and \
       '.accessibilityHidden(true)' in rank_status, \
    "Only the current rank should carry a purple status pill; locked status stays neutral and the row keeps its combined accessibility label."

for text in (
    'CreatorProgressDisplay.shouldShowInitialLoading(',
    'isLoading: isLoadingQuests, hasLoadedValue: hasLoadedQuests',
    'CreatorProgressDisplay.shouldShowBlockingFailure(',
    'failed: questsUnavailable, hasLoadedValue: hasLoadedQuests',
    'if questsUnavailable { questRefreshNotice }',
    'if quests.isEmpty { emptyActivityCard }',
    'else { activityList }',
    'Text("Tasks & rewards")',
    'Text("Loading tasks…")',
    'Text("Tasks couldn’t load")',
    'Text("Check your connection.")',
    'Text("No tasks available")',
    'isLoading: isLoadingStreak, hasLoadedValue: streak != nil',
    'if streakUnavailable {',
    'staleStreakNotice',
    '} else if streakUnavailable {',
    'Text("Streak couldn’t load")',
    "CreatorQuestService.load(expectedOwnerID: ownerID)",
    "CreatorProgressionService.checkIn(",
    "CreatorProgressDisplay.weeklyBonusSummary(",
    "CreatorProgressDisplay.weeklyBonusAccessibilitySummary(",
    "CreatorStreakCycleDial(",
    "for index in 0..<7 {",
    "index < progress",
    "isDark ? CosignTheme.darkSoftBorder.opacity(0.55) : CosignTheme.softBorder",
    '.font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())',
    '.font(.system(size: 7, weight: .bold, design: .rounded))',
    '.frame(width: 62, height: 62)',
    'Text("\\(progress)/7")',
    'accessibilityElement(children: .ignore)',
    'accessibilityLabel(CreatorProgressDisplay.weeklyBonusAccessibilitySummary(',
    "Text(quest.description)",
    'Label("Try again", systemImage: "arrow.clockwise")',
    'accessibilityIdentifier("creator.progress.tasks.retry")',
    'accessibilityIdentifier("creator.progress.streak.retry")',
    'accessibilityIdentifier("creator.progress.tasks.empty")',
    "ViewThatFits(in: .horizontal)",
    "dynamicTypeSize.isAccessibilitySize ? 56 : 44",
    'return "Bonus awarded · +\\(creditsAwarded.formatted()) Credits"',
    'return "\\(checkins.formatted()) \\(noun) this week · Longest: \\(longestStreakDays.formatted()) days"',
    'CreatorProgressDisplay.acceptsRequest(',
    '.task { await watchAuthChanges() }',
    'for await (_, session) in client.auth.authStateChanges',
    'clearAccountScopedState(ownerID: ownerID)',
    'hasLoadedQuests = false',
):
    assert text in quest, f"Missing Creator progress state/server contract: {text}"

quest_root = quest[quest.index("struct CreatorQuestListView: View {"):]
quest_body = swift_block(quest_root, "var body: some View {")
back_button_start = quest_body.index("Button { dismiss() } label: {")
back_button_end = quest_body.index("if !workspaceHeaderIsPresented", back_button_start)
back_button = quest_body[back_button_start:back_button_end]
assert 'dynamicTypeSize.isAccessibilitySize ? "Office" : "Back to Office"' in back_button and \
       '.accessibilityLabel("Back to Office")' in back_button and \
       '.accessibilityHint("Returns to the Office screen.")' in back_button, \
    "The Progress back action should stay compact at accessibility sizes while retaining its full spoken destination."

assert "let statusColor = isComplete" in quest and \
    "CosignTheme.darkSuccessInk : CosignTheme.successInk" in quest and \
    ": (hasVerifiedActivity ? ink : muted)" in quest, \
    "Quest status should distinguish completed work from repeatable progress and rewards."

assert 'static func load(expectedOwnerID: UUID)' in quest_service
assert 'let requestClient = try CosignBackend.client(accessToken: session.accessToken)' in quest_service
assert 'requestClient\n            .rpc("get_my_creator_quests"' in quest_service
assert 'expectedOwnerID: expectedOwnerID, activeOwnerID: session.user.id' in quest_service
assert 'expectedOwnerID: expectedOwnerID, activeOwnerID: activeOwnerID' in quest_service
assert 'let result = try await CreatorQuestService.load(expectedOwnerID: ownerID)' in quest
assert 'let rows: [CreatorQuest] = try await CosignBackend.client' not in quest_service

for text in (
    'quests = []',
    'streak = nil',
):
    # Clearing verified data is allowed only when changing signed-in owners.
    assert quest.count(text) == 1, f"Unexpected destructive refresh clearing: {text}"

def swift_block(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

quest_action_button = swift_block(quest, "private func actionButton(")
assert "nextStep.action()" in quest_action_button
assert ".frame(minHeight: 44)" in quest_action_button and ".contentShape(Rectangle())" in quest_action_button, \
    "Quest navigation actions must keep their 44pt hit area."
assert "dismiss()" not in quest_action_button, \
    "Quest actions replace the root NavigationStack route; a second dismiss can race that navigation."
quest_title = swift_block(quest, "private func activityTitle(")
assert "Text(quest.title)" in quest_title and "Text(quest.description)" in quest_title
assert quest_title.count(".fixedSize(horizontal: false, vertical: true)") == 2 and \
    ".lineLimit(" not in quest_title, \
    "Quest titles and requirement copy must remain uncapped and wrap vertically."
for marker, action_name, message in (
    ("private var questUnavailableCard:", "questRetryButton", "Task load failures"),
    ("private var questRefreshNotice:", "questRefreshRetryButton", "Stale task refresh notices"),
    ("private var staleStreakNotice:", "staleStreakRetryButton", "Stale streak notices"),
):
    notice = swift_block(quest, marker)
    assert "if dynamicTypeSize.isAccessibilitySize" in notice and \
           "VStack(alignment: .leading" in notice and action_name in notice and \
           "else {" in notice and "HStack(alignment: .center" in notice, \
        f"{message} must stack copy and retry at accessibility sizes, while keeping a compact standard-size row."
streak_card = swift_block(quest, "private var streakCard:")
assert 'Text(streakCycleDescription(streak))' in streak_card and \
       'if dynamicTypeSize.isAccessibilitySize {\n                        VStack(alignment: .leading' in streak_card and \
       'CreatorStreakCycleDial(' in streak_card, \
    "Weekly bonus details should stack at accessibility sizes while retaining the standard-size cycle dial."
assert 'if dynamicTypeSize.isAccessibilitySize {\n                        VStack(alignment: .leading, spacing: 8) {\n                            streakLoadErrorTitle' in streak_card and \
       'streakRetryButton' in streak_card, \
    "The initial streak failure and retry should use a leading stack at accessibility sizes."
quest_route_start = role_desk.index("case .quests:\n                    screenWithNavigationDock(CreatorQuestListView(")
quest_route = role_desk[quest_route_start:role_desk.index("case .profile:\n", quest_route_start)]
assert "onOpenProfile: { path = [.profile] }" in quest_route
assert "onOpenBoard: boardReady ? { selectWorkspaceTab(.board) } : nil" in quest_route
assert "onOpenDeals: dealsReady ? { selectWorkspaceTab(.deals) } : nil" in quest_route
assert "coversTopScrollContent: true" in quest_route, \
    "Quests must mask pinned-header content at accessibility sizes"

rank_path_route_start = role_desk.index("case .rankPath:\n")
rank_path_route = role_desk[rank_path_route_start:role_desk.index("case .quests:\n", rank_path_route_start)]
assert "coversTopScrollContent: true" in rank_path_route, \
    "Rank Path's pinned accessibility header must mask content as it scrolls underneath."
navigation_dock_helper = swift_block(role_desk, "private func screenWithNavigationDock<Content: View>(")
assert "if coversTopScrollContent {" in navigation_dock_helper and \
       "dynamicTypeSize.isAccessibilitySize ? 122 : 62" in navigation_dock_helper and \
       "dynamicTypeSize.isAccessibilitySize ? 12 : 8" in navigation_dock_helper and \
       "headerHeight / (headerHeight + fadeBelowHeader)" in navigation_dock_helper, \
    "Rank Path's shared top-content mask must stay opaque through the accessibility header."

office = role_desk[role_desk.index("struct CreatorOfficeView"):]
office_card = swift_block(office, "private func progressionCard")
rank_summary = swift_block(office, "private func rankSummary")
streak_summary = swift_block(office, "@ViewBuilder private var loginStreakSummary")
streak_failure_row = swift_block(office, "@ViewBuilder private var loginStreakFailureRow")
streak_retry_button = swift_block(office, "private var loginStreakRetryButton")
office_body = swift_block(office, "var body: some View")
office_route_start = role_desk.index("case .office:\n")
office_route = role_desk[office_route_start:role_desk.index("case .wallet:\n", office_route_start)]
assert "creditBalance(snapshot.credits_balance" in office_card
assert "loginStreakSummary" in office_card and "rankSummary(snapshot)" in office_card
assert "snapshot.milestones_completed" not in office_card, "The rank ring already communicates progression."
assert "ViewThatFits(in: .horizontal)" in rank_summary
assert "Text(\"Current rank\")" in office
assert 'Text("\\(remaining.formatted()) Credits to go")' in office
assert "ViewThatFits(in: .horizontal)" in streak_summary
assert "if dynamicTypeSize.isAccessibilitySize {\n            VStack(alignment: .leading, spacing: 6)" in streak_failure_row
assert "else {\n            HStack(spacing: 9)" in streak_failure_row
assert "dynamicTypeSize.isAccessibilitySize ? 44 : 36" in streak_retry_button
assert "background(Color.white.opacity(0.11)" not in streak_summary
assert 'Text("Login streak")' in office
assert 'Text("\\(streak.checkins_this_week)/7 this week")' in office
assert '"Checked in today"' in office
assert "navigationDock: AnyView(navigationDockInset)" in office_route
assert "includesBottomDockInset: false" in office_route, \
    "Office must not get a second, outer dock inset when it insets its own ScrollView."
office_dock_inset = office_body.index(".safeAreaInset(edge: .bottom, spacing: 0) {")
assert office_body.index(".refreshable { await loadProgression() }") < office_dock_inset, \
    "The dock must inset the Office ScrollView itself so its resting viewport ends above tappable rows."
assert "if includesBottomDockInset {" in role_desk and "page.safeAreaInset(edge: .bottom, spacing: 0)" in role_desk, \
    "Other pushed workspace pages should keep their existing shared dock inset."
office_ui_test = swift_block(ui_test, "func testStagingCreatorAccountSignInOpensCreatorDesk()")
assert 'XCTAssertTrue(questsAction.isHittable,' in office_ui_test, \
    "The Staging UI regression must verify Quests is tappable before scrolling at the Office resting position."
assert '.refreshable { await loadProgression() }' in office
assert '@State private var progressionLoadGeneration = 0' in office
assert '@State private var loginStreakLoadGeneration = 0' in office
assert 'progressionRequest == progressionLoadGeneration' in office
assert 'streakRequest == loginStreakLoadGeneration' in office

time_zone_save = swift_block(quest, "private func saveTimeZone(_ identifier: String) async")
reservation = time_zone_save.index(
    "guard CreatorProgressDisplay.canBeginTimeZoneSave(isSaving: isSavingTimeZone) else { return }"
)
generation_reservation = time_zone_save.index("timeZoneSaveGeneration += 1")
loading_reservation = time_zone_save.index("isSavingTimeZone = true")
owner_lookup = time_zone_save.index("guard let ownerID = prepareOwnerForRequest() else {")
owner_recheck = time_zone_save.index("let currentOwnerID = try? CreatorProgressionService.currentOwnerID()")
owner_fence = time_zone_save.index("guard confirmLoadedOwner(", owner_recheck)
save_rpc = time_zone_save.index("CreatorProgressionService.saveTimeZone(")
assert reservation < generation_reservation < loading_reservation < owner_lookup < owner_recheck < owner_fence < save_rpc, \
    "Time-zone save must reserve synchronously before awaiting owner lookup and fence the owner before writing."
assert "expectedOwnerID: ownerID" in time_zone_save[owner_fence:save_rpc]
service_save = swift_block(progression_service, "static func saveTimeZone(")
session_lookup = service_save.index("let session = try await currentClient.auth.session")
session_owner_check = service_save.index("authenticatedOwnerID: session.user.id", session_lookup)
latest_owner_check = service_save.index(
    "authenticatedOwnerID: currentClient.auth.currentSession?.user.id", session_owner_check
)
pinned_client = service_save.index("CosignBackend.client(accessToken: session.accessToken)", latest_owner_check)
save_call = service_save.index('.rpc("set_my_creator_time_zone"', pinned_client)
assert session_lookup < session_owner_check < latest_owner_check < pinned_client < save_call
assert "Your signed-in account changed. Refresh progress before saving." in progression_service
assert "defer {\n            if request == timeZoneSaveGeneration { isSavingTimeZone = false }\n        }" in time_zone_save, \
    "Only the active time-zone save may release its reserved loading state."

time_zone_value_start = quest.index("Text(selectedTimeZone ?? streak.time_zone)")
time_zone_value_end = quest.index("\n                            }", time_zone_value_start)
accessibility_time_zone_value = quest[time_zone_value_start:time_zone_value_end]
assert ".fixedSize(horizontal: false, vertical: true)" in accessibility_time_zone_value
assert ".lineLimit(" not in accessibility_time_zone_value, \
    "The accessibility-size time-zone identifier must grow vertically for long valid IANA names."

assert "NOT LIVE" not in quest
assert "sample progress" not in quest.lower()
assert "No active Credits reward" not in quest
assert "verified actions" not in quest
assert "Retry to check today’s status." not in quest
assert 'Label("Retry tasks"' not in quest
assert 'Label("Retry check-in"' not in quest
print("Creator progression screen state contracts passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$display_source" \
    "$repo_root/ios/tests/creator-progression-ui/CreatorProgressDisplayTests.swift" \
    -o "$test_dir/creator-progression-ui-tests"
"$test_dir/creator-progression-ui-tests"

python3 - "$progression_service" "$test_dir/CreatorProgressionSnapshot.swift" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
start = source.index('struct CreatorProgressionSnapshot: Decodable {')
end = source.index('\nstruct CreatorTimeZonePreferenceSnapshot:', start)
Path(sys.argv[2]).write_text('import Foundation\n\n' + source[start:end] + '\n')
PY
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CreatorProgressionSnapshot.swift" \
    "$repo_root/ios/tests/creator-progression-ui/CreatorProgressionSnapshotTests.swift" \
    -o "$test_dir/creator-progression-snapshot-tests"
"$test_dir/creator-progression-snapshot-tests"

python3 - "$quest_service" "$test_dir/DailyCreatorQuestModels.swift" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
def swift_block(src: str, marker: str) -> str:
    start = src.index(marker)
    opening = src.index("{", start)
    depth = 0
    for i in range(opening, len(src)):
        if src[i] == "{":
            depth += 1
        elif src[i] == "}":
            depth -= 1
            if depth == 0:
                return src[start:i + 1]
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

blocks = [
    swift_block(source, "struct DailyCreatorQuest: Decodable, Identifiable, Equatable {"),
    swift_block(source, "struct DailyCreatorQuestSnapshot: Equatable {"),
    swift_block(source, "struct DailyCreatorQuestSnapshotPayload: Decodable {"),
    swift_block(source, "enum CreatorQuestServiceOwnerPolicy {"),
]
Path(sys.argv[2]).write_text("import Foundation\n\n" + "\n\n".join(blocks) + "\n")
PY
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/DailyCreatorQuestModels.swift" \
    "$repo_root/ios/tests/creator-progression-ui/DailyCreatorQuestTests.swift" \
    -o "$test_dir/daily-creator-quest-tests"
"$test_dir/daily-creator-quest-tests"
