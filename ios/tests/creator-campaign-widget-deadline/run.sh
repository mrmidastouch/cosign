#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-widget-deadline.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  -parse-as-library \
  "$repo_root/ios/CosignWidget/Shared/CosignCreatorWidgetSnapshot.swift" \
  "$repo_root/ios/tests/creator-campaign-widget-deadline/main.swift" \
  -o "$test_dir/creator-campaign-widget-deadline-tests"
"$test_dir/creator-campaign-widget-deadline-tests"

python3 - "$repo_root/ios/CosignWidget/Sources/CosignCreatorProgressWidget.swift" \
  "$repo_root/ios/CosignWidget/Shared/CosignCreatorWidgetSnapshot.swift" \
  "$repo_root/ios/Cosign/Sources/CreatorWidgetTimelineBridge.swift" \
  "$repo_root/ios/Cosign/Sources/CreatorCampaignCalendarView.swift" \
  "$repo_root/ios/Cosign/Sources/CosignApp.swift" \
  "$repo_root/ios/Cosign/Sources/RoleDeskViews.swift" \
  "$repo_root/ios/tests/creator-campaign-widget-deadline/main.swift" \
  "$repo_root/ios/Cosign/Sources/CosignBackend.swift" \
  "$repo_root/ios/Cosign/Sources/CreatorDealsService.swift" \
  "$repo_root/ios/tests/creator-campaign-widget-deadline/CreatorDeadlineWidgetBridgeTests.swift" \
  "$test_dir/BridgeTests.swift" <<'PY'
from pathlib import Path
import sys

widget, shared, bridge, calendar, app, desk, tests, backend, deals, bridge_tests = [
    Path(path).read_text() for path in sys.argv[1:-1]
]
assert "nextApplicationsCloseEntry(after: now)" in widget
assert "acceptsApplications(at: entry.date)" in widget
assert 'heading(title: "CAMPAIGN CLOSED")' in widget
assert "CampaignIntakePresentation.isOpen(" in bridge
assert "applicationsCloseAt: card.applications_close_at.flatMap(PublicCampaignPageRules.timestamp)" in bridge
assert "CosignCreatorDeadlineWidget()" in widget
assert "CosignCreatorDeadlineWidgetSnapshotStore.widgetKind" in widget
assert "struct CosignCreatorDeadlineWidget" in widget
assert ".privacySensitive()" in widget
assert 'Label("\\(status(snapshot)) · \\(dateLabel(snapshot))", systemImage: "calendar")' in widget
assert "CosignCreatorPrivateWidgetStore.shared?.deadline()" in shared
assert "CosignCreatorPrivateWidgetStore.shared?.progress()" in shared
assert "CosignCreatorPrivateWidgetStore.shared?.saveProgress(snapshot, binding: binding)" in shared
assert "CosignCreatorPrivateWidgetStore.shared?.saveDeadline(snapshot, binding: binding)" in shared
assert "CosignCreatorPrivateWidgetStore.shared?.clearDeadline(binding: binding)" in shared
campaign_store_start = shared.index("enum CosignCreatorCampaignWidgetSnapshotStore {")
campaign_store_end = shared.index("struct CosignCreatorDeadlineWidgetSnapshot", campaign_store_start)
campaign_store = shared[campaign_store_start:campaign_store_end]
assert 'static let storageKey = "cosign.creator-campaign-widget.v1"' in campaign_store
assert "UserDefaults(suiteName: appGroupIdentifier)" in campaign_store
assert "CosignCreatorPrivateWidgetStore" not in campaign_store, \
    "The public campaign widget must remain independent of private session binding."

assert "var setCreatorWidgetSessionAccess" in bridge
assert "static func currentBinding(for ownerID: UUID) -> CreatorWidgetBinding?" in bridge
assert "binding.authSessionID == identity.sessionID" in bridge
assert "static func activate(identity: EmailRecoverySessionPolicy.Identity)" in bridge
assert "ownerID: identity.ownerID, authSessionID: authSessionID" in bridge
assert "binding.ownerID != identity?.ownerID || binding.authSessionID != identity?.sessionID" in bridge
assert "static func refresh(\n        expectedSession: EmailRecoverySessionPolicy.Identity," in bridge
assert "CreatorWidgetTimelineBridge.currentBinding(for: binding.ownerID) == binding" in bridge
assert "guard CosignCreatorDeadlineWidgetSnapshotStore.clear(binding: binding) else { return }" in bridge
assert "CosignCreatorPrivateWidgetStore.Binding" in shared
assert "session.binding == binding" in shared
assert "func activate(ownerID: UUID, authSessionID: UUID) -> Bool" in shared
assert "let generation: UUID" in shared
assert "func invalidate()" in shared
assert "func clearDeadline(binding: Binding) -> Bool" in shared
assert "var activeBinding: Binding? { load()?.binding }" in shared

assert "await CreatorDeadlineWidgetTimelineBridge.refresh(" in calendar
assert "expectedSession: active, fallbackDeadlines: page.deadlines" in calendar
assert "CreatorCampaignCalendarService.materializeDueSoonReminders(" in calendar
assert "expectedOwnerID: active.ownerID" in calendar
calendar_load = calendar[calendar.index("@MainActor private func loadPage("):]
assert calendar_load.index("deadlines = page.deadlines") < calendar_load.index("await CreatorDeadlineWidgetTimelineBridge.refresh(")
assert "guard request == generation, scenePhase == .active, visibleSession == active" in calendar_load
calendar_auth_start = calendar.index("@MainActor private func watchAuthChanges() async {")
calendar_auth = calendar[calendar_auth_start:]
assert "CreatorDeadlineWidgetTimelineBridge.clear" not in calendar_auth, \
    "An auth watcher must not clear a binding-owned deadline on an unconfirmed calendar read."
assert "clear(binding: binding)" in bridge

assert "CosignCreatorDeadlineWidgetSnapshotStore.isCalendarURL(url)" in app
assert ".environment(\\.setCreatorWidgetSessionAccess, setCreatorWidgetSessionAccess)" in app
access_start = app.index("private func setCreatorWidgetSessionAccess(ownerID: UUID, allowed: Bool) {")
access_end = app.index("@MainActor\n    private func acceptAuthenticatedSession", access_start)
access = app[access_start:access_end]
assert "verifiedWorkspaceLinkOwnerID == ownerID" in access
assert "identity.ownerID == ownerID" in access
assert "CreatorWidgetTimelineBridge.activate(identity: identity)" in access
assert "CreatorWidgetTimelineBridge.clear()" in access
assert "CreatorWidgetTimelineBridge.clearIfSessionChanged(to: identity)" in app

readiness_start = desk.index("private var creatorWidgetRouteReadiness: String {")
readiness_end = desk.index("    var body: some View {", readiness_start)
readiness = desk[readiness_start:readiness_end]
assert 'case .creator:\n            creatorDeskEnabled ? "ready" : "unavailable"' in readiness
assert "case .ready:\n                    route = .creator" in desk
creator_desk_start = desk.index("struct CreatorDeskView: View {")
creator_desk = desk[creator_desk_start:]
refresh_start = creator_desk.index("private func refresh() async {")
refresh_end = creator_desk.index("    private func acceptsRefresh(request:", refresh_start)
refresh = creator_desk[refresh_start:refresh_end]
assert "let requestIdentity = EmailAuthService.recoveryIdentity(session)" in refresh
assert "case .ready(let profileID) = try await OnboardingResumeService.creator()" in refresh
assert "profile.id == profileID" in refresh
assert "EmailAuthService.activeRecoveryIdentity == requestIdentity" in refresh
assert "setCreatorWidgetSessionAccess(ownerID, true)" in refresh
assert refresh.index("EmailAuthService.activeRecoveryIdentity == requestIdentity") \
    < refresh.index("setCreatorWidgetSessionAccess(ownerID, true)") \
    < refresh.index("await CreatorDeadlineWidgetTimelineBridge.refresh(expectedSession: requestIdentity)")
assert "creatorWidgetRouteReadiness != \"ready\"" in desk
snapshot_refresh_start = desk.index("private func refreshCreatorWidgetSnapshot(ownerID: UUID) async {")
snapshot_refresh_end = desk.index("/// Claims the server-checked login reward", snapshot_refresh_start)
snapshot_refresh = desk[snapshot_refresh_start:snapshot_refresh_end]
assert "let widgetBinding = CreatorWidgetTimelineBridge.currentBinding(for: ownerID)" in snapshot_refresh
assert "await publishCreatorWidgetSnapshot(snapshot, binding: widgetBinding)" in snapshot_refresh
progression_start = desk.index("@MainActor private func loadProgression() async {")
progression_end = desk.index("    private func progressionCard(", progression_start)
progression_segment = desk[progression_start:progression_end]
assert progression_segment.index("let widgetBinding = CreatorWidgetTimelineBridge.currentBinding(for: ownerID)") \
    < progression_segment.index("CreatorProgressionService.load(expectedOwnerID: ownerID)")
assert "authSessionA1" in tests and "authSessionA2" in tests
assert "A pre-invalidation same-session fetch cannot write after reactivation" in tests
assert "A pre-invalidation same-session empty fetch cannot clear after reactivation" in tests

assert "UserDefaults(suiteName: suiteName)" in tests
assert "CosignCreatorWidgetSnapshotStore.appGroupIdentifier" not in tests, \
    "Private session tests must use only the disposable suite."
assert "routeToCreatorCalendarIfReady(pendingCreatorCalendarRoute)" in desk
print("Campaign Board deadline and owner-bound Creator Calendar widget are wired.")


def declaration(source, marker):
    start = source.index(marker)
    depth = 0
    for index in range(source.index("{", start), len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed declaration: {marker}")


# Use the actual private widget store with a disposable suite instead of the App Group.
binding_lookup = declaration(bridge, "static func currentBinding(for ownerID:")
app_group_binding = "CosignCreatorPrivateWidgetStore.shared?.activeBinding"
assert binding_lookup.count(app_group_binding) == 1
binding_lookup = binding_lookup.replace(app_group_binding, "FixtureDeadlineStore.store.activeBinding")
deadline_bridge = declaration(bridge, "enum CreatorDeadlineWidgetTimelineBridge {")
deadline_bridge = deadline_bridge.replace("CosignCreatorDeadlineWidgetSnapshotStore.", "FixtureDeadlineStore.")
definitions = [
    declaration(backend, "enum EmailRecoverySessionPolicy {"),
    declaration(deals, "enum CosignDealStage:"),
    declaration(deals, "enum CreatorDealPageRules {"),
    declaration(calendar, "struct CreatorCampaignDeadline:"),
    declaration(calendar, "struct CreatorDeadlineWidgetRecord:"),
    "typealias CreatorWidgetBinding = CosignCreatorPrivateWidgetStore.Binding",
    "@MainActor\nenum CreatorWidgetTimelineBridge {\n" + binding_lookup + "\n}",
    "@MainActor\n" + deadline_bridge,
]
marker = "// Insert production deadline bridge and binding declarations."
assert bridge_tests.count(marker) == 1
Path(sys.argv[-1]).write_text(bridge_tests.replace(marker, "\n\n".join(definitions)))
PY

"$swift_compiler" \
  -swift-version 6 \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  -parse-as-library \
  "$repo_root/ios/CosignWidget/Shared/CosignCreatorWidgetSnapshot.swift" \
  "$test_dir/BridgeTests.swift" \
  -o "$test_dir/creator-deadline-widget-bridge-tests"
"$test_dir/creator-deadline-widget-bridge-tests"
