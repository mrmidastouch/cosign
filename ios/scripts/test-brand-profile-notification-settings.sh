#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
preferences_view="$repo_root/ios/Cosign/Sources/NotificationPreferencesView.swift"
inbox="$repo_root/ios/Cosign/Sources/InAppNotificationsView.swift"
backend="$repo_root/ios/Cosign/Sources/CosignBackend.swift"

xcrun swiftc -frontend -parse "$source" "$preferences_view" "$inbox" "$backend"
python3 - "$source" "$inbox" "$backend" <<'PY'
from pathlib import Path
import sys

source, inbox, backend = (Path(path).read_text() for path in sys.argv[1:])
brand = source.split("struct BrandProfileEditorView: View", 1)[1]
settings = brand.split("private var moreSection: some View {", 1)[1].split(
    "private func settingsRow", 1
)[0]

assert "if CosignBackend.notificationPreferencesEnabled {" in settings, \
    "Brand settings must use notification preference availability in both Release and Preview."
assert "NotificationPreferencesView(role: .brand)" in settings, \
    "Brand settings must open the role-scoped Brand preferences."
assert 'settingsRow("Notifications", symbol: "bell.badge", isExternal: false)' in settings
assert 'accessibilityIdentifier("brand-profile.notification-settings")' in settings
assert 'accessibilityHint("Manage Brand notification preferences.")' in settings
assert "Team access, preferences, and account" in settings
assert "NotificationPreferencesView(role: .creator)" not in settings, \
    "The Brand settings menu must not route to Creator preferences."

inbox_action = inbox.split("if CosignBackend.notificationPreferencesEnabled {", 1)[1].split("if unreadCount", 1)[0]
assert "preferencesPresented = true" in inbox_action
assert ".sheet(isPresented: $preferencesPresented)" in inbox
assert "NotificationPreferencesView(role: role)" in inbox
preferences_flag = backend.split("static var notificationPreferencesEnabled: Bool {", 1)[1].split("static var pushRegistrationEnabled", 1)[0]
assert "NativeNotificationPreferences.isEnabled(" in preferences_flag
assert "backendConfigured: (try? configuration.get()) != nil" in preferences_flag

print("Brand profile and notification inbox use the same role-scoped preferences gate.")
PY
