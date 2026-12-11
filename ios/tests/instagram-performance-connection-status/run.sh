#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
view_file="$repo_root/ios/Cosign/Sources/CreatorPerformanceView.swift"
social_panel_file="$repo_root/ios/Cosign/Sources/CreatorYouTubeConnectionPanel.swift"
connection_service_file="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
performance_service_file="$repo_root/ios/Cosign/Sources/CreatorPerformanceService.swift"
test_source="$repo_root/ios/tests/instagram-performance-connection-status/InstagramPerformanceConnectionStatusTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-instagram-connection-status.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$view_file" "$social_panel_file" "$connection_service_file" "$performance_service_file"

python3 - "$view_file" "$social_panel_file" "$connection_service_file" "$performance_service_file" "$test_source" "$test_dir/extracted.swift" <<'PY'
from pathlib import Path
import sys

view_path, social_panel_path, connection_service_path, performance_service_path, test_path, output_path = map(Path, sys.argv[1:])
view = view_path.read_text()
social_panel = social_panel_path.read_text()
connection_service = connection_service_path.read_text()
performance_service = performance_service_path.read_text()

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
    'enum CreatorInstagramPerformanceConnectionStatusPolicy {'
)
connection_reference = extract_declaration(
    view,
    'struct CreatorInstagramPerformanceConnection: Identifiable, Equatable {'
)
refreshable_connection_policy = extract_declaration(
    view,
    'enum CreatorInstagramPerformanceConnectionPolicy {'
)
refresh_error = extract_declaration(
    performance_service,
    'enum CreatorInstagramPerformanceServiceError: Error, Equatable {'
)

instagram = view.split('private struct CreatorInstagramPerformanceSection', 1)[1]
reload = instagram.split('private func reload(expectedOwnerID: UUID? = nil) async {', 1)[1]
reload = reload.split('\n    @MainActor\n    private func refresh(', 1)[0]
connection_lookup = reload.index('CampaignApplicationService.listCreatorConnections(')
refreshable_connection_mapping = reload.index('refreshableConnections = connections.compactMap')
status_resolution = reload.index('connectionStatus = CreatorSocialConnectionStatus.resolve(')
status_owner_binding = reload.index('connectionStatusOwnerID = currentOwner')
metrics_lookup = reload.index('CreatorInstagramPerformanceService.load(expectedOwnerID: currentOwner)')
failure_retention = reload.index('CreatorInstagramPerformanceConnectionStatusPolicy.shouldPreserveAfterFailure(')
assert connection_lookup < refreshable_connection_mapping < status_resolution < status_owner_binding < metrics_lookup < failure_retention, (
    'Read and owner-bind refreshable Instagram connections before loading profile metrics.'
)
assert 'creatorUserID: currentOwner' in reload
owner_verification = reload.index('guard client.auth.currentSession?.user.id == currentOwner else')
assert connection_lookup < owner_verification < refreshable_connection_mapping, (
    'Bind refresh targets only after confirming the list response still belongs to the active owner.'
)
assert 'if !preserveConnectionStatus {\n                connectionStatus = .unavailable\n                refreshableConnections = []\n                connectionStatusOwnerID = nil' in reload, (
    'Clear linked-account refresh actions after a connection-list, owner, or account-change failure.'
)
assert 'creatorUserID: currentOwner' in reload
owner_guard = reload.index('guard client.auth.currentSession?.user.id == currentOwner else')
assert connection_lookup < owner_guard < refreshable_connection_mapping
assert 'connectionStatusOwnerID = nil\n        connectionStatus = .checking' in reload
assert 'CreatorSocialConnectionStatus.resolve(' in reload
empty_state = extract_declaration(
    instagram,
    'private func emptyConnectionState(allowsRefresh: Bool) -> some View {'
)
connected_state = extract_declaration(empty_state, 'if connectionStatus.isConnected {')
assert 'CreatorInstagramConnectionPanel(' not in connected_state, (
    'A confirmed connection with no metric rows must not offer Add another account.'
)
assert 'Button("Refresh profile counts")' in connected_state
assert 'refresh(connectionID: connection.id)' in connected_state
assert 'if allowsRefresh && NativeInstagramConnectionService.isConfigured' in connected_state
assert 'CreatorInstagramConnectionPanel(' in empty_state and 'connectionStatus: connectionStatus' in empty_state, (
    'Only disconnected or unresolved states should use the connection panel.'
)
assert 'else if let connection = refreshableConnections.first' in empty_state and \
       'await refresh(connectionID: connection.id)' in empty_state, (
    'After OAuth, request the first linked account directly even before a metrics row exists.'
)
assert 'ForEach(refreshableConnections) { connection in' in connected_state, (
    'Render a separate refresh target for each linked account without report rows.'
)
assert 'detail: "Your account settings and saved metrics haven’t been changed."' in instagram
assert 'Your connected account and saved metrics haven’t been changed.' not in instagram, (
    'Metrics error copy must not claim an account is connected when its status is disconnected or unknown.'
)
assert 'emptyConnectionState(allowsRefresh: connectionStatusOwnerID != nil)' in instagram, (
    'Allow refresh after metrics failure only while a successfully owner-bound connection list remains.'
)
refresh = instagram.split('private func refresh(connectionID: UUID) async {', 1)[1]
refresh = refresh.split('\n    @MainActor\n    private func refresh(_ account:', 1)[0]
assert 'guard let expectedOwnerID = connectionStatusOwnerID' in refresh
assert 'expectedOwnerID: expectedOwnerID' in refresh
assert 'guard connectionStatusOwnerID == expectedOwnerID else { return }' in refresh
assert refresh.index('accounts.removeAll { $0.id == connectionID }') < refresh.rindex('await reload(expectedOwnerID: expectedOwnerID)')
account_card = extract_declaration(instagram, 'private func accountCard(_ account: CreatorInstagramPerformanceAccount) -> some View {')
assert 'connectionStatusOwnerID == nil' in account_card, (
    'Do not enable profile refresh from a cached metrics row when current connection ownership is unknown.'
)

connection_list = connection_service.split('static func listCreatorConnections(', 1)[1]
connection_list = connection_list.split('\n    // requestID', 1)[0]
assert 'expectedCreatorID: creatorUserID' in connection_list
assert 'creator_user_id == creatorUserID' in connection_list

refresh_start = performance_service.index('static func refresh(connectionID: UUID, expectedOwnerID: UUID) async throws {')
refresh_body = performance_service[refresh_start:]
refresh_body = refresh_body.split('\n    private static func parse(', 1)[0]
assert refresh_body.index('session.user.id == expectedOwnerID') < refresh_body.index('functions.invoke(')
assert 'CreatorInstagramPerformanceRefreshParameters(connection_id: connectionID)' in refresh_body
assert refresh_body.rindex('activeSession.user.id == expectedOwnerID') > refresh_body.index('functions.invoke(')

output_path.write_text(
    'import Foundation\n\n'
    + social_state + '\n\n'
    + social_status + '\n\n'
    + retention + '\n\n'
    + connection_reference + '\n\n'
    + refreshable_connection_policy + '\n\n'
    + refresh_error + '\n\n'
    + test_path.read_text()
)
PY

"$swift_compiler" \
  -parse-as-library \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/extracted.swift" \
  -o "$test_dir/instagram-performance-connection-status-tests"
"$test_dir/instagram-performance-connection-status-tests"
