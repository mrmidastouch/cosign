#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/NotificationPreferencesService.swift"
view="$repo_root/ios/Cosign/Sources/NotificationPreferencesView.swift"
app="$repo_root/ios/Cosign/Sources/CosignApp.swift"
backend="$repo_root/ios/Cosign/Sources/CosignBackend.swift"
policy="$repo_root/ios/Cosign/Sources/NativePushRegistrationPolicy.swift"
migration="$repo_root/supabase/migrations/20261022000400_apns_device_registration.sql"
transfer_migration="$repo_root/supabase/migrations/20261022000600_apns_device_account_switch.sql"
previous_owner_cleanup_migration="$repo_root/supabase/migrations/20261104000200_apns_foreign_installation_cleanup.sql"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-notification-permission-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation' 'import UserNotifications'
  sed -n '/^enum NotificationPlatformPermission: Equatable {/,/^}/p' "$source"
} > "$test_dir/NotificationPlatformPermission.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  -framework UserNotifications \
  "$test_dir/NotificationPlatformPermission.swift" \
  "$repo_root/ios/Cosign/Tests/NotificationPlatformPermissionTests.swift" \
  -o "$test_dir/notification-platform-permission-tests"
"$test_dir/notification-platform-permission-tests"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$policy" \
  "$repo_root/ios/Cosign/Tests/NativePushRegistrationPolicyTests.swift" \
  -o "$test_dir/native-push-registration-policy-tests"
"$test_dir/native-push-registration-policy-tests"

python3 - "$source" "$view" "$app" "$backend" "$policy" "$migration" "$transfer_migration" "$previous_owner_cleanup_migration" <<'PY'
from pathlib import Path
import sys

service = Path(sys.argv[1]).read_text()
view = Path(sys.argv[2]).read_text()
app = Path(sys.argv[3]).read_text()
backend = Path(sys.argv[4]).read_text()
policy = Path(sys.argv[5]).read_text()
migration = Path(sys.argv[6]).read_text()
transfer_migration = Path(sys.argv[7]).read_text()
previous_owner_cleanup_migration = Path(sys.argv[8]).read_text()

assert 'UNUserNotificationCenter.current().notificationSettings()' in service
assert 'center.requestAuthorization(options: [.alert, .badge, .sound])' in service
assert 'static func requestPlatformPermission() async -> NotificationPlatformPermission' in service
assert '#if os(iOS)\n        case .ephemeral: self = .temporary\n        #endif' in service
assert 'requestPermissionFromUserAction()' in view
assert 'setPushEnabled(_ enabled: Bool) async' in view
assert 'NativePushRegistrationCoordinator.shared.reconcile()' in view
assert 'if feedback == .pushPermissionDenied {' in view
assert 'Label("Open iOS Settings", systemImage: "arrow.up.right.square")' in view
assert '.accessibilityIdentifier("notification-preferences-open-ios-settings")' in view
assert 'UIApplication.openSettingsURLString' in view
assert 'UIApplication.shared.open(url)' in view
assert 'status: "Not active"' in view
assert 'Push alerts won’t arrive until Cosign’s delivery service is enabled. iOS permission alone doesn’t send them.' in view
assert 'status: "Available"' in view
assert 'title: "In-app notifications"' in view
assert 'Campaign and deal updates appear here.' in view
assert 'title: "Push alerts"' in view
assert 'horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize' in view
assert 'if stacksStatusRows {' in view
assert 'Text("Push alerts")' in view
assert 'Toggle(item.title, isOn: categoryBinding(item.key))' in view
settings = view[view.index('private var settingsCards: some View {'):view.index('private var unavailableCard: some View {')]
assert 'item.description' not in settings, "Category rows should not repeat explanatory copy."
assert 'Saves notification preferences for this workspace role.' in view
assert 'if let attempt {' in view and 'guard attempt.ownerID == ownerID else {' in view
assert 'ownerID: ownerID, role: role.rawValue, requestID: UUID(), mode: mode' in view
assert 'expectedVersion: current.version' in view
assert 'try store.save(next)' in view and 'next = attempt' in view, \
    "Preference retries must reuse the durable request for the signed-in owner and role"
assert 'p_request_id: attempt.requestID' in service
assert '.refreshable { await refreshSavedChoices() }' in view
assert '.onChange(of: scenePhase)' in view and 'Task { await refreshSavedChoices() }' in view
assert 'await watchAuthChanges()' in view
assert 'Account changed. Latest choices loaded.' in view
assert '.rpc("get_my_notification_preferences"' in service
assert '.rpc("save_my_notification_preferences_for_owner"' in service
assert '.rpc("save_my_notification_email_preference_for_owner"' in service
assert 'p_expected_user_id: expectedUserID' in service
assert 'let activeOwnerID = authClient.auth.currentSession?.user.id' in service
assert 'guard activeOwnerID == expectedUserID, activeOwnerID == sessionOwnerID else {' in service
assert '.rpc("has_my_push_notification_consent")' in service
assert '.rpc("register_my_apns_device"' in service
assert '.rpc("revoke_my_apns_device"' in service
registration = service.split('static func registerAPNsDevice(', 1)[1].split(
    '@discardableResult\n    static func revokeAPNsDevice(', 1
)[0]
revocation = service.split('@discardableResult\n    static func revokeAPNsDevice(', 1)[1].split(
    'fileprivate static func revokeAPNsDevice(', 1
)[0]
pinned_revocation = service.split('fileprivate static func revokeAPNsDevice(', 1)[1].split(
    'static func clearPreviousOwnerAPNsInstallation(', 1
)[0]
assert 'let session = try await authClient.auth.session' in registration
assert 'let requestClient = try CosignBackend.client(accessToken: session.accessToken)' in registration
assert 'try await requestClient\n            .rpc("register_my_apns_device"' in registration
assert 'guard let ownerAfterRequest = authClient.auth.currentSession?.user.id' in registration
assert 'ownerAfterRequest == session.user.id' in registration
assert 'let session = try await authClient.auth.session' in revocation
assert 'revokeAPNsDevice(installationID: installationID, accessToken: session.accessToken)' in revocation
assert 'CosignBackend.client(accessToken: accessToken, session: transport)' in pinned_revocation
assert 'try await requestClient\n            .rpc("revoke_my_apns_device"' in pinned_revocation
assert 'auth.session' not in pinned_revocation and 'currentSession' not in pinned_revocation
assert 'guard authClient.auth.currentSession?.user.id == session.user.id' in revocation
assert 'expectedOwnerID: UUID' in service
assert 'NativePushRegistrationPolicy.mayCommitRegistration(' in service
assert 'saveRegistrationAttemptOwnerID(ownerID)' in service
assert 'clearRegistrationAttemptOwnerID(ifMatching: ownerID)' in service
assert 'SecItemAdd' in service and 'kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly' in service
assert 'registerForRemoteNotifications()' in service
assert 'authenticatedOwnerChanged(client.auth.currentSession?.user.id)' in service
assert 'launchState.observeOwner(ownerID)' in service
assert 'NativePushRegistrationPolicy.decision(' in service
assert 'registrationConfiguration()' in service
assert 'registeredOwnerID' in service
assert 'performSignOut' in service
assert 'NativePushRegistrationPolicy.mayHaveServerRegistration(' in service
assert 'registrationAttemptOwnerID: APNsDeviceKeychain.registrationAttemptOwnerID()' in service
sign_out = service.split('func performSignOut(', 1)[1].split(
    'private func revokeCurrentOwnerDeviceBeforeSignOut(', 1
)[0]
assert sign_out.index('try await revokeCurrentOwnerDeviceBeforeSignOut(ownerID: ownerID)') < sign_out.index('try await signOut()')
assert 'Keep sign-out available offline' not in sign_out
retirement = service.split('func retireInstallationAfterSessionRevocation(', 1)[1].split(
    'private func retireExistingInstallation(', 1
)[0]
assert retirement.index('await reconciliationTask?.value') < retirement.index('await retireExistingInstallation(')
assert 'sessionRetirementTask = task' in retirement and 'sessionRetirementTask = nil' in retirement
assert 'guard !signOutInProgress, sessionRetirementTask == nil else { return }' in service
cleanup = service.split('private func retireExistingInstallation(', 1)[1]
assert cleanup.index('client.auth.currentSession?.user.id != ownerID') < cleanup.index('NotificationPreferencesService.revokeAPNsDevice(')
assert 'installationID: installationID, accessToken: accessToken, transport: transport' in cleanup
assert cleanup.index('existingInstallationID() == installationID') < cleanup.index('clearRegistrationOwnerState(for: ownerID)')
apple = app.split('private func checkAppleCredential()', 1)[1].split('private func signOutLocally()', 1)[0]
assert apple.index('CosignBackend.invalidateAppleSession(check)') < apple.index('retireInstallationAfterSessionRevocation(') < apple.index('CosignBackend.endInvalidatedAppleSession(accessToken: token)')
assert 'ownerID: check.identity.ownerID, accessToken: token' in apple
assert 'didRegisterForRemoteNotificationsWithDeviceToken' in app
assert 'didFailToRegisterForRemoteNotificationsWithError' in app
assert 'applicationDidBecomeActive' in app
assert 'NativePushRegistrationCoordinator.shared.performSignOut' in app
assert 'NativePushRegistrationCoordinator.shared.performSignOut' in backend
assert 'backendEnvironment == "production"' in policy
assert 'apnsEnvironment == expectedAPNsEnvironment' in policy
assert 'create table cosign_private.apns_device_registrations' in migration
assert 'grant execute on function public.register_my_apns_device' in migration
assert 'grant execute on function public.revoke_my_apns_device' in migration
assert 'notification_preferences_revoke_apns_after_opt_out' in migration
assert 'registration.device_id = p_device_id' in transfer_migration
assert 'registration.bundle_id = v_bundle_id' in transfer_migration
assert 'registration.user_id <> v_actor' in transfer_migration
assert 'create function public.clear_previous_owner_apns_installation(' in previous_owner_cleanup_migration
assert "v_bundle_id <> 'com.join-cosign.ios'" in previous_owner_cleanup_migration
assert 'registration.device_id = p_device_id' in previous_owner_cleanup_migration
assert 'registration.bundle_id = v_bundle_id' in previous_owner_cleanup_migration
assert 'registration.user_id <> v_actor' in previous_owner_cleanup_migration
assert 'grant execute on function public.clear_previous_owner_apns_installation(uuid, text)\n  to authenticated' in previous_owner_cleanup_migration
assert 'from public, anon, authenticated' in previous_owner_cleanup_migration
cleanup = service.split('static func clearPreviousOwnerAPNsInstallation(', 1)[1].split(
    'static func load(', 1
)[0]
assert 'let session = try await authClient.auth.session' in cleanup
assert 'bundleID == "com.join-cosign.ios"' in cleanup
assert 'CosignBackend.client(accessToken: session.accessToken)' in cleanup
assert '.rpc("clear_previous_owner_apns_installation"' in cleanup
assert 'guard authClient.auth.currentSession?.user.id == session.user.id' in cleanup
coordinator = service.split('private func performReconciliation() async {', 1)[1].split(
    'private func registrationConfiguration()', 1
)[0]
assert 'APNsDeviceKeychain.registeredOwnerID()' in coordinator
assert 'APNsDeviceKeychain.registrationAttemptOwnerID()' in coordinator
assert 'clearPreviousOwnerAPNsInstallation(' in coordinator
assert 'APNsDeviceKeychain.clearRegistrationOwnerState(for: previousOwnerID)' in coordinator
assert coordinator.index('clearPreviousOwnerAPNsInstallation(') < coordinator.index(
    'hasPushConsentAcrossRoles('
), "Stale owners must be cleared before new-owner push consent or registration is evaluated."
cleanup_call = coordinator.split('clearPreviousOwnerAPNsInstallation(', 1)[1].split(
    'launchState.observeOwner(ownerID)', 1
)[0]
assert 'APNsDeviceKeychain.clearRegistrationOwnerState(for: previousOwnerID)' in cleanup_call
assert cleanup_call.index('client.auth.currentSession?.user.id == ownerID') < cleanup_call.index(
    'APNsDeviceKeychain.clearRegistrationOwnerState(for: previousOwnerID)'
)
assert '} catch {' in cleanup_call and 'return' in cleanup_call.split('} catch {', 1)[1], \
    "A failed server cleanup must stop registration under the new account."
assert 'in_app_notification_queue_push' in migration
assert "coalesce((v_categories ->> v_category)::boolean, false) is not true" in migration
assert "coalesce((preference.category_preferences ->> job.category)::boolean, false) is true" in migration
assert 'grant execute on function public.claim_notification_push_jobs(integer, uuid)\n  to service_role' in migration
claim = migration.split('create function public.claim_notification_push_jobs(', 1)[1].split(
    'create function public.finish_notification_push_job(', 1
)[0]
for field in ('device_token', 'environment', 'bundle_id'):
    assert f"'{field}'" in claim, f"push claim must return APNs target {field}"
for private_field in ('target_path', 'campaign_id', 'deal_id', 'message_body', 'notification_title'):
    assert private_field not in claim, f"push claim must not return {private_field}"
print("Notification preference state, retry, and account-scoping checks passed.")
PY
