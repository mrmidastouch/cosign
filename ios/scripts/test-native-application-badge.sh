#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
policy="$repo_root/ios/Cosign/Sources/NativePushRegistrationPolicy.swift"
policy_test="$repo_root/ios/Cosign/Tests/NativeApplicationBadgePolicyTests.swift"
notifications_service="$repo_root/ios/Cosign/Sources/InAppNotificationsService.swift"
bell="$repo_root/ios/Cosign/Sources/InAppNotificationsView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-application-badge.XXXXXX")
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
  -o "$test_dir/native-application-badge-policy-tests"
"$test_dir/native-application-badge-policy-tests"

python3 - "$notifications_service" "$bell" <<'PY'
from pathlib import Path
import sys

notifications_service, bell = map(lambda path: Path(path).read_text(), sys.argv[1:])
start = notifications_service.index("static func totalUnreadCount(")
end = notifications_service.index("\n    static func markRead(", start)
total_unread = notifications_service[start:end]
assert 'rpc("count_my_unread_in_app_notifications")' not in notifications_service
assert total_unread.count('rpc("count_my_unread_in_app_notifications_for_role"') == 2
assert 'NotificationCountParameters(p_role: .creator)' in total_unread
assert 'NotificationCountParameters(p_role: .brand)' in total_unread
assert 'addingReportingOverflow' in total_unread
assert 'enum NativeApplicationBadgeCoordinator' in notifications_service
assert 'isCurrentOwner(expectedOwnerID)' in notifications_service
assert 'settings.badgeSetting == .enabled' in notifications_service
assert 'NativeApplicationBadgePolicy.displayedCount(' in notifications_service
assert 'setBadgeCount(badgeCount)' in notifications_service
assert 'setBadgeCount(0)' in notifications_service
assert 'NativeApplicationBadgeCoordinator.refresh(expectedOwnerID: ownerID)' in bell
assert 'NativeApplicationBadgeCoordinator.clear()' in bell
print('Native application badge reconciliation checks passed.')
PY
