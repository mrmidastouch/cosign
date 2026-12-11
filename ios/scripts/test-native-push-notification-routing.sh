#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
policy="$repo_root/ios/Cosign/Sources/NativePushNotificationTapPolicy.swift"
policy_test="$repo_root/ios/Cosign/Tests/NativePushNotificationTapPolicyTests.swift"
app="$repo_root/ios/Cosign/Sources/CosignApp.swift"
desks="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
notifications="$repo_root/ios/Cosign/Sources/InAppNotificationsView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-native-push-route.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$policy" "$policy_test" \
  -o "$test_dir/native-push-notification-tap-policy-tests"
"$test_dir/native-push-notification-tap-policy-tests"

python3 - "$policy" "$app" "$desks" "$notifications" <<'PY'
from pathlib import Path
import sys

policy, app, desks, notifications = map(lambda path: Path(path).read_text(), sys.argv[1:])

assert 'userNotificationCenter(\n        _ center: UNUserNotificationCenter,\n        didReceive response:' in app
assert 'NativePushNotificationTapPolicy.notificationID(' in app
assert 'NativePushNotificationTapPolicy.shouldClearPendingDestination(' in app
assert 'NativePushNotificationTapPolicy.pendingNotificationDefaultsKey' in app
assert 'case notifications(initialNotificationID: UUID?)' in desks
assert desks.count('setWorkspaceRoot(nil, detailPath: [.notifications(initialNotificationID: notificationID)])') == 2
assert 'onPushNotificationRouted(notificationID)' in desks
assert 'initialNotificationID: notificationID' in desks
assert 'InAppNotificationsService.list(\n                    role: role, expectedOwnerID: ownerID, before: pageCursor' in notifications
assert 'NativePushNotificationTapPolicy.shouldContinueNotificationLookup(' in notifications
assert 'NativePushNotificationLookupEnd.resolve(' in notifications
assert 'Button(initialPushLookupActionTitle)' in notifications
assert 'canRetry: lookupEnd.hasAnotherSearchBatch' in notifications
assert 'actionTitle: "Continue search"' in notifications
assert 'initialPushLookupStarted = false' in notifications
assert 'The search paused. Retry to open this alert.' in notifications
assert 'await open(row)' in notifications
assert 'APNs data is only a notification ID hint' in notifications
print('Native push notification tap routing integration checks passed.')
PY
