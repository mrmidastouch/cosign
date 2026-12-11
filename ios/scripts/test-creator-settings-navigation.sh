#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
profile_view="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
workspace_view="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
preferences_view="$repo_root/ios/Cosign/Sources/NotificationPreferencesView.swift"
preferences_service="$repo_root/ios/Cosign/Sources/NotificationPreferencesService.swift"
appearance_view="$repo_root/ios/Cosign/Sources/AppearanceSettingsView.swift"

xcrun swiftc -frontend -parse "$profile_view" "$workspace_view" "$preferences_view" "$preferences_service" "$appearance_view"

python3 - "$profile_view" "$workspace_view" "$preferences_view" "$preferences_service" "$appearance_view" <<'PY'
from pathlib import Path
import sys

profile, workspace, preferences, service, appearance = [Path(path).read_text() for path in sys.argv[1:]]
creator_settings = profile.split("private var moreSection: some View {", 1)[1].split(
    "private func settingsRow(", 1
)[0]
creator_editor = profile.split("struct CreatorProfileEditorView: View", 1)[1].split(
    "struct BrandProfileEditorView: View", 1
)[0]
profile_route = workspace.split("case .profile:\n                    screenWithNavigationDock(", 1)[1].split(
    "case .notifications", 1
)[0]
office_profile_card = workspace.rsplit("private var profileCard: some View {", 1)[1].split(
    "private func sectionTitle(", 1
)[0]

assert "if CosignBackend.notificationPreferencesEnabled {" in creator_settings
assert "NotificationPreferencesView(role: .creator)" in creator_settings
assert 'settingsRow("Notifications", symbol: "bell.badge")' in creator_settings
assert 'accessibilityIdentifier("creator-profile.notification-settings")' in creator_settings
assert 'accessibilityHint("Manage Creator notification preferences.")' in creator_settings
assert "Button(action: onOpenAppearance)" in creator_settings
assert 'settingsRow("Appearance", symbol: "circle.lefthalf.filled")' in creator_settings
assert "rpc(\"get_my_notification_preferences\"" in service
assert "rpc(\"save_my_notification_preferences_for_owner\"" in service
assert "rpc(\"save_my_notification_email_preference_for_owner\"" in service
assert "p_expected_user_id: expectedUserID" in service
assert 'navigationTitle("Preferences")' in preferences
assert "navigationDock: AnyView?" in creator_editor
assert ".safeAreaInset(edge: .bottom, spacing: 0)" in creator_editor
assert "if workspaceHeaderIsPresented, let navigationDock" in creator_editor
assert "navigationDock: AnyView(navigationDockInset)" in profile_route
assert "includesBottomDockInset: false" in profile_route
assert "onOpenAppearance: { path.append(.appearance) }" in profile_route
assert "Button(action: onOpenProfile)" in office_profile_card

appearance_route = workspace.split("case .appearance:\n                    screenWithNavigationDock(", 1)[1].split(
    "case .dailyFeatured", 1
)[0]
assert "AppearanceSettingsView(" in appearance_route
assert "includesWorkspaceHeader: false" in appearance_route
assert '.navigationTitle("Appearance")' in appearance
assert 'Text("Appearance")' not in appearance, \
    "Appearance should use its native navigation title without repeating it in the page body."

print("Creator settings retain gated notification preferences, preserve the native Appearance title, and keep the profile form above its shared dock.")
PY
