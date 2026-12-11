#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/NotificationPreferencesView.swift"
service="$repo_root/ios/Cosign/Sources/NotificationPreferencesService.swift"
backend_policy="$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift"
test_source="$repo_root/ios/tests/notification-preferences-owner-context/RefreshFailurePolicyTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-notification-preferences.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

xcrun swiftc -frontend -parse "$view" "$service"

{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum NotificationPreferencesRefreshFailureDisposition:/,/^}/p' "$view"
    sed -n '/^enum NotificationPreferencesPushPermissionRequestPolicy {/,/^}/p' "$view"
    sed -n '/^enum NotificationPreferencesLoadRequestPolicy {/,/^}/p' "$view"
    sed -n '/^enum NotificationPreferencesOperationRequestPolicy {/,/^}/p' "$view"
    sed -n '/^struct NotificationPreferenceSnapshot:/,/^struct PushNotificationPreferenceSnapshot:/{ /^struct PushNotificationPreferenceSnapshot:/d; p; }' "$service"
    sed -n '/^enum NotificationPreferenceError:/,/^}/p' "$service"
    cat "$test_source"
} > "$test_dir/NotificationPreferencesRefreshFailureTests.swift"
xcrun swiftc \
    -parse-as-library \
    "$backend_policy" \
    "$test_dir/NotificationPreferencesRefreshFailureTests.swift" \
    -o "$test_dir/notification-preferences-refresh-tests"
"$test_dir/notification-preferences-refresh-tests"

python3 - "$view" "$service" <<'PY'
from pathlib import Path
import sys

view, service = [Path(path).read_text() for path in sys.argv[1:]]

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

content_panel = block(view, "@ViewBuilder private func glassPanel<Shape: InsettableShape>")
assert "CosignTheme.contentGlassWash" in content_panel
assert "CosignTheme.darkSurface" in content_panel
assert "CosignTheme.darkAppearanceAccent.opacity(0.08)" in content_panel
assert ".glassEffect(" not in content_panel, "Settings cards must not borrow gray-prone navigation glass."
assert ".ultraThinMaterial" not in content_panel, "Settings cards need stable authored fills."

assert 'title: "In-app notifications"' in view
assert 'detail: "Campaign and deal updates appear here."' in view
assert 'title: "Email updates"' in view
assert 'detail: "Email alerts aren’t being delivered yet. Your saved choice will apply once delivery is available."' in view
assert 'title: "Push alerts"' in view
assert 'status: "Not active"' in view
assert 'detail: "Push alerts won’t arrive until Cosign’s delivery service is enabled. iOS permission alone doesn’t send them."' in view
assert 'sender setup' not in view, "The sender domain is configured; report delivery availability rather than sender setup."
assert 'Allow notifications' not in view, "Do not request OS permission before remote push delivery is configured."
assert 'Email preferences aren’t available' not in view
assert 'Text("Choose your alerts")' in view
assert 'Text("Notification preferences")' not in view, \
    "The settings content should not repeat the Notifications navigation title."
assert 'accessibilityHint("Controls \\(item.title.lowercased()) alerts for email and push when those channels are available.")' in view
assert 'accessibilityIdentifier("notification-preferences-save")' in view
assert 'accessibilityIdentifier("notification-preferences-reload")' in view
assert 'Button("Reload saved choices")' in view

feedback_panel = block(view, 'private func feedbackPanel(')
settings_button_start = feedback_panel.index('Button {')
settings_button_end = feedback_panel.index('.accessibilityIdentifier("notification-preferences-open-ios-settings")', settings_button_start)
settings_button = feedback_panel[settings_button_start:settings_button_end]
assert '.frame(minHeight: 44, alignment: .leading)' in settings_button and \
       '.contentShape(Rectangle())' in settings_button, \
    'The conditional Open iOS Settings recovery action must retain a reliable 44pt target.'

save_enabled = block(view, "private var saveButtonEnabled: Bool")
assert "!saving && !refreshing && !loading" in save_enabled
assert "!(attempt == nil && (failed || !hasChanges))" in save_enabled
save_button_start = view.index("Button(saveButtonTitle)")
save_button_end = view.index("if attempt != nil || failed", save_button_start)
save_button = view[save_button_start:save_button_end]
assert ".foregroundStyle(saveButtonEnabled ? actionForeground : muted)" in save_button
assert "saveButtonEnabled\n                                ? actionFill" in save_button
assert ": (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface)" in save_button
assert "saveButtonEnabled ? Color.clear : cardBorder" in save_button
assert ".disabled(!saveButtonEnabled)" in save_button

load_start = view.index('@MainActor private func load(discarding')
load_end = view.index('/// Refreshes server-owned preferences', load_start)
load = view[load_start:load_end]
assert 'let requestGeneration = loadGeneration' in load
assert load.count('requestGeneration == loadGeneration') >= 3
assert 'NotificationPreferencesLoadRequestPolicy.accepts(' in load
assert 'store.load(ownerID: requestOwnerID, role: role.rawValue)' in load
assert 'if value.version <= pending.expectedVersion' in load
assert 'discardedAttempt.ownerID == requestOwnerID, discardedAttempt.role == role.rawValue' in load
assert 'try store.clear(discardedAttempt)' in load

assert '@State private var loadGeneration = 0' in view
assert '@State private var activeRefreshID: UUID?' in view
assert '@State private var activeSaveID: UUID?' in view
assert '@State private var activePermissionRequestID: UUID?' in view
auth_watch_start = view.index('@MainActor private func watchAuthChanges() async {')
auth_watch_end = view.index('@MainActor private func clearLoadedPreferences()', auth_watch_start)
auth_watch = view[auth_watch_start:auth_watch_end]
assert auth_watch.index('loadGeneration += 1') < auth_watch.index('clearLoadedPreferences()'), \
    'Auth changes must invalidate older preference loads before clearing prior-owner state.'

refresh_start = view.index('@MainActor private func refreshSavedChoices() async {')
refresh_end = view.index('@MainActor private func watchAuthChanges()', refresh_start)
refresh = view[refresh_start:refresh_end]
assert 'guard self.loadedOwnerID == loadedOwnerID else { return }' in refresh
assert 'guard self.loadedOwnerID == requestOwnerID else {' in refresh
assert 'case .clearPreviousOwner:' in refresh and 'case .ignoreStaleFailure:' in refresh
assert 'value != previousSaved.category_preferences[key]' in refresh, \
    'Reload retains only edited category keys while adopting newer untouched choices.'
assert 'currentSession?.user.id' in refresh
assert 'activeRefreshID = requestID' in refresh
assert 'requestID: requestID, activeRequestID: activeRefreshID' in refresh
assert 'guard !Task.isCancelled, activeRefreshID == requestID else { return }' in refresh

clear_state = block(view, '@MainActor private func clearLoadedPreferences()')
assert 'activeRefreshID = nil' in clear_state and 'refreshing = false' in clear_state
assert 'activeSaveID = nil' in clear_state and 'saving = false' in clear_state

save_start = view.index('@MainActor private func save() async {')
save_end = view.index('@MainActor private func setPushEnabled', save_start)
save = view[save_start:save_end]
assert 'activeSaveID = executionID' in save
assert 'requestID: executionID, activeRequestID: activeSaveID' in save
assert save.count('activeSaveID == executionID') >= 4, \
    'A stale save result must not apply after an account transition or a newer save.'
assert save.index('try store.save(next)') < save.index('NotificationPreferencesService.save(next, role: role)'), \
    'The exact owner/role-bound request must be durable before sending.'
assert 'guard let mode = NotificationPreferenceSaveMode.select(' in save
assert save.index('feedback = .combinedSaveUnavailable') < save.index('try store.save(next)')
assert 'confirmed.superseded ? .updatedElsewhere : .saved' in save
assert 'try store.clear(next)' in save

assert 'rpc("get_my_notification_settings"' in service
assert 'rpc("save_my_notification_settings_for_owner"' in service
assert 'error.code == "PGRST202"' in service
assert 'p_request_id: attempt.requestID' in service
assert 'attempt.acceptsReadback(latest, confirmedVersion: confirmedVersion)' in service
assert 'rpc("get_my_notification_preferences"' in service
assert 'rpc("save_my_notification_preferences_for_owner"' in service
assert 'rpc("save_my_notification_email_preference_for_owner"' in service
assert 'p_expected_user_id: expectedUserID' in service
assert "p_expected_version: expectedVersion" in service
assert "p_request_id: requestID" in service
assert "guard current.authorizationStatus == .notDetermined" in service
assert "requestAuthorization(options: [.alert, .badge, .sound])" in service

assert '@State private var permissionRequestInProgress = false' in view
assert 'permissionRequestInProgress || attempt != nil' in view
assert 'NotificationPreferencesPushPermissionRequestPolicy.mayBeginRequest(' in view
assert '.disabled(disabled || (!pushEnabled && !CosignBackend.pushRegistrationEnabled))' in view, \
    'A closed push gate must prevent opt-in while leaving an existing preference reversible.'

permission_request = block(service, 'func requestPermissionFromUserAction() async')
assert permission_request.index('guard CosignBackend.pushRegistrationEnabled else { return .unavailable }') < \
       permission_request.index('NotificationPreferencesService.requestPlatformPermission()'), \
    'The coordinator must check the push opt-in before requesting system permission.'
configuration = block(service, 'private func registrationConfiguration()')
assert configuration.index('guard CosignBackend.pushRegistrationEnabled else { return nil }') < \
       configuration.index('return APNsDeviceRegistrationConfiguration('), \
    'The coordinator must withhold registration configuration when push is closed.'
reconciliation = block(service, 'private func performReconciliation() async')
assert 'let configuration = registrationConfiguration()' in reconciliation
assert 'configuration: configuration' in reconciliation
assert 'case let .register(token):\n            guard let configuration,' in reconciliation
assert reconciliation.count('UIApplication.shared.registerForRemoteNotifications()') == \
       service.count('UIApplication.shared.registerForRemoteNotifications()') == 2, \
    'All attempts to request a token must go through reconciliation and its gated configuration.'

permission_start = view.index('@MainActor private func setPushEnabled(_ enabled: Bool) async {')
permission_flow = view[permission_start:]
permission_prompt = permission_flow.index(
    'await NativePushRegistrationCoordinator.shared.requestPermissionFromUserAction()'
)
assert permission_flow.index('guard enabled else {') < permission_flow.index('guard CosignBackend.pushRegistrationEnabled') < permission_prompt
assert permission_flow.index('permissionRequestInProgress = true') < permission_prompt
assert 'activePermissionRequestID = requestID' in permission_flow[:permission_prompt]
assert 'requestID: requestID, activeRequestID: activePermissionRequestID' in permission_flow[:permission_prompt]
assert permission_flow.index('let expectedOwnerID = loadedOwnerID') < permission_prompt
assert 'NotificationPreferencesPushPermissionRequestPolicy.mayApplyResult(' in permission_flow[:permission_prompt], \
    'The permission prompt must begin only for the currently loaded account.'
assert permission_flow.index(
    'NotificationPreferencesPushPermissionRequestPolicy.mayApplyResult(', permission_prompt
) > permission_prompt, 'A late permission result must be checked against the active account.'
assert 'guard !Task.isCancelled' in permission_flow[permission_prompt:]
assert 'if loadedOwnerID == expectedOwnerID {' in permission_flow[permission_prompt:]
assert 'if let activeOwnerID, self.loadedOwnerID == activeOwnerID' in permission_flow[permission_prompt:]

print("Notification preference presentation, save-state styling, accessibility, and server-write checks passed.")
PY
