#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
view_file="$repo_root/ios/Cosign/Sources/CreatorPerformanceView.swift"
social_panel_file="$repo_root/ios/Cosign/Sources/CreatorYouTubeConnectionPanel.swift"
connection_service_file="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
native_connection_file="$repo_root/ios/Cosign/Sources/NativeTikTokConnectionService.swift"
campaign_view_file="$repo_root/ios/Cosign/Sources/CreatorCampaignCalendarView.swift"
test_source="$repo_root/ios/tests/tiktok-performance-connection-status/TikTokPerformanceConnectionStatusTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-tiktok-connection-status.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$view_file" "$social_panel_file" "$connection_service_file" \
  "$native_connection_file" "$campaign_view_file"

python3 - "$view_file" "$social_panel_file" "$connection_service_file" "$native_connection_file" "$campaign_view_file" "$test_source" "$test_dir/extracted.swift" <<'PY'
from pathlib import Path
import sys

view_path, social_panel_path, connection_service_path, native_connection_path, campaign_view_path, test_path, output_path = map(Path, sys.argv[1:])
view = view_path.read_text()
social_panel = social_panel_path.read_text()
connection_service = connection_service_path.read_text()
native_connection = native_connection_path.read_text()
campaign_view = campaign_view_path.read_text()

def extract_declaration(source, declaration):
    start = source.index(declaration)
    open_brace = source.index('{', start)
    depth = 0
    for index in range(open_brace, len(source)):
        if source[index] == '{':
            depth += 1
        elif source[index] == '}':
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f'Unclosed declaration: {declaration}')

social_status = extract_declaration(social_panel, 'enum CreatorSocialConnectionStatus: Equatable {')
social_state = extract_declaration(connection_service, 'enum CosignSocialConnectionState: String, Codable {')
retention = extract_declaration(
    view,
    'enum CreatorTikTokPerformanceConnectionStatusPolicy {'
)
permission_policy = extract_declaration(
    view,
    'enum CreatorTikTokPerformancePermissionPolicy {'
)

reload = view.split('private func reload(expectedOwnerID: UUID? = nil) async {', 1)[1]
reload = reload.split('\n    @MainActor\n    private func watchAuthChanges()', 1)[0]
connection_lookup = reload.index('CampaignApplicationService.listCreatorConnections(')
status_resolution = reload.index('tikTokConnectionStatus = CreatorSocialConnectionStatus.resolve(')
status_owner_binding = reload.index('connectionStatusOwnerID = activeOwner')
metrics_lookup = reload.index('CreatorPerformanceService.load(expectedOwnerID: activeOwner)')
failure_retention = reload.index('TikTokPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(')
assert connection_lookup < status_resolution < status_owner_binding < metrics_lookup < failure_retention, (
    'Read and owner-bind TikTok connection status before loading performance rows.'
)
assert 'if !preserveConnectionStatus {\n                tikTokConnectionStatus = .unavailable' in reload, (
    'Clear connection status on list or owner failure, while preserving same-owner metrics failure state.'
)
assert 'switch tikTokConnectionStatus' in view
assert 'case .disconnected:' in view and 'Connect TikTok and enable metrics' in view
assert 'case .checking:' in view and 'case .unavailable:' in view
assert 'tikTokConnections = connections.filter { $0.platform == .tiktok }' in reload
assert 'pendingTikTokConnectionCard(connection)' in view
assert 'creator-performance-tiktok-sync-retry-' in view
assert 'CreatorTikTokPerformancePermissionPolicy.shouldOfferPermissionForEmptyReport(' in view
assert 'connectButton(title: "Allow performance data", targetConnectionID: account.id)' in view
assert 'targetConnectionID: connection.id' in view
assert 'targetConnectionID: targetConnectionID' in view
assert 'start.target_connection_id == targetConnectionID' in native_connection
assert 'response.connection.id != targetConnectionID' in native_connection
assert 'targetConnectionID: connectionID' in campaign_view
assert 'performance_account_mismatch' in native_connection
completion = native_connection.split('private static func completeAuthorization(', 1)[1].split(
    'private static func cancel(', 1
)[0]
assert completion.count('functions.invoke(') == 1 and '.rpc("get_my_tiktok_oauth_completion_receipt"' in completion
assert 'await cancel(' not in completion
assert completion.count('sessionIsCurrent(identity, on: authClient)') >= 3
assert 'p_expected_scopes: saved.scope.scopes' in completion
assert 'p_expected_target_connection_id: saved.targetConnectionID' in completion
assert 'client.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expected' in native_connection
recovered = view.split('case .recoveredConnection:', 1)[1].split('case .cancelled:', 1)[0]
assert 'await reload(expectedOwnerID: expectedOwnerID)' in recovered
assert 'CreatorPerformanceService.refresh(' not in recovered
for source in (view, campaign_view):
    unresolved = source.split('case .completionUnconfirmed:', 1)[1].split('case .failed:', 1)[0]
    assert 'await reload(' in unresolved and 'await refresh(' not in unresolved
failed_empty_report = view.split('} else if loadFailed && accounts.isEmpty {', 1)[1].split('} else if accounts.isEmpty {', 1)[0]
assert 'performancePermissionCard(' not in failed_empty_report, (
    'A failed performance read must not be treated as proof that TikTok permission is missing.'
)
assert 'pendingTikTokConnectionCard(connection)' in failed_empty_report, (
    'Keep sync-pending accounts visible without starting a scope request.'
)

output_path.write_text(
    'import Foundation\n\n'
    + social_state + '\n\n'
    + social_status + '\n\n'
    + retention + '\n\n'
    + permission_policy + '\n\n'
    + test_path.read_text()
)
PY

"$swift_compiler" \
  -parse-as-library \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/extracted.swift" \
  -o "$test_dir/tiktok-performance-connection-status-tests"
"$test_dir/tiktok-performance-connection-status-tests"
