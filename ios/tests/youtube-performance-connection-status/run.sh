#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
service_file="$repo_root/ios/Cosign/Sources/CreatorPerformanceService.swift"
view_file="$repo_root/ios/Cosign/Sources/CreatorPerformanceView.swift"
connection_service_file="$repo_root/ios/Cosign/Sources/NativeYouTubeConnectionService.swift"
authorization_recovery_file="$repo_root/ios/Cosign/Sources/NativeYouTubeAuthorizationRecovery.swift"
callback_policy_file="$repo_root/ios/Cosign/Sources/NativeAuthCallbackURL.swift"
panel_file="$repo_root/ios/Cosign/Sources/CreatorYouTubeConnectionPanel.swift"
calendar_file="$repo_root/ios/Cosign/Sources/CreatorCampaignCalendarView.swift"
test_source="$repo_root/ios/tests/youtube-performance-connection-status/YouTubeConnectionStatusPolicyTests.swift"
browser_test_source="$repo_root/ios/tests/youtube-performance-connection-status/YouTubeBrowserReturnTests.swift"
finish_fixture_source="$repo_root/ios/tests/youtube-performance-connection-status/YouTubeFinishAuthorizationFixture.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-youtube-connection-status.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$service_file" "$view_file" "$connection_service_file" "$authorization_recovery_file" "$callback_policy_file" "$panel_file" "$calendar_file"

python3 - "$service_file" "$view_file" "$connection_service_file" "$authorization_recovery_file" "$callback_policy_file" "$panel_file" "$calendar_file" "$test_source" "$browser_test_source" "$finish_fixture_source" "$test_dir/extracted.swift" "$test_dir/finish-fixture.swift" <<'PY'
from pathlib import Path
import sys

service_path, view_path, connection_service_path, recovery_path, callback_policy_path, panel_path, calendar_path, test_path, browser_test_path, fixture_path, output_path, fixture_output_path = map(Path, sys.argv[1:])
service = service_path.read_text()
view = view_path.read_text()
connection_service = connection_service_path.read_text()
recovery = recovery_path.read_text()
callback_policy = callback_policy_path.read_text()
panel = panel_path.read_text()
calendar = calendar_path.read_text()

def declaration(source, signature):
    start = source.index(signature)
    open_brace = source.index('{', start)
    depth = 0
    for index in range(open_brace, len(source)):
        if source[index] == '{':
            depth += 1
        elif source[index] == '}':
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f'Unclosed declaration: {signature}')

callback_policy_declaration = declaration(callback_policy, 'enum NativeYouTubeConnectionPolicy {')
channel_candidate = declaration(connection_service, 'struct NativeYouTubeChannelCandidate:')
saved_authorization = declaration(recovery, 'struct NativeYouTubeSavedAuthorization:')
authorization_store = declaration(recovery, '@MainActor\nenum NativeYouTubeSavedAuthorizationStore {')
pending_selection = declaration(connection_service, 'struct NativeYouTubePendingChannelSelection:')
state_request = declaration(connection_service, 'private struct NativeYouTubeStateRequest:')
selection_request = declaration(connection_service, 'private struct NativeYouTubeSelectionRequest:')
channel_list_request = declaration(connection_service, 'private struct NativeYouTubeChannelListRequest:')
channel_list_response = declaration(connection_service, 'private struct NativeYouTubeChannelListResponse:')
connection_receipt = declaration(connection_service, 'private struct NativeYouTubeConnectionReceipt:')
complete_response = declaration(connection_service, 'private struct NativeYouTubeCompleteResponse:')
cancel_acknowledgement = declaration(connection_service, 'private struct NativeYouTubeCancelAcknowledgement:')
function_error = declaration(connection_service, 'private struct NativeYouTubeFunctionError:')
recovery_parameters = declaration(connection_service, 'private struct NativeYouTubeRecoveryParameters:')
recovery_options = declaration(connection_service, 'private struct NativeYouTubeRecoveryOptions:')
outcome = declaration(connection_service, 'enum NativeYouTubeConnectionOutcome: Equatable {')
finish = declaration(connection_service, 'private static func finishAuthorization(')
cancel = declaration(connection_service, 'private static func cancel(client: SupabaseClient, state: String) async -> Bool {')
resume = declaration(connection_service, 'private static func resumeAuthorization(in standard:')
resume_helpers = [declaration(connection_service, marker) for marker in (
    'private struct StandardSession', 'static func resumeStandardAuthorization(',
    'private static func standardSession(for session:', 'private static func loadAuthorization(in standard:',
    'private static func settle(', 'private static func readSelectionReceipt(', 'private static func stillSaved(',
    'private static func reconnectReceipt(',
)]

assert 'catch {\n            result = nil\n        }' in finish, (
    'A browser dismissal, dropped callback, or malformed callback must enter receipt recovery.'
)
assert finish.index('if Task.isCancelled') < finish.index('let receiptSession')
assert 'let checkOptions = canRecoverChannelOptions && (result == "multiple_channels" || result == nil)' in finish
assert 'NativeYouTubeStateRequest(action: "complete", state: state)' in finish
assert finish.count('EmailAuthService.activeRecoveryIdentity == identity') >= 4, (
    'The original owner and auth-session identity must be checked before and after receipt and option reads.'
)
assert 'CosignBackend.client(accessToken: session.accessToken, session: receiptSession)' in finish
assert 'return reconnectReceipt(completion.connection.id, expectedConnectionID: expectedConnectionID)' in finish
assert 'Set(options.channels.map(\\.channel_id)).count == options.channels.count' in finish
assert 'return .chooseChannel(NativeYouTubePendingChannelSelection(' in finish and \
       'ownerID: identity.ownerID, channels: options.channels' in finish
assert finish.rstrip().endswith('return .completionUnconfirmed\n    }'), (
    'An unconfirmed attempt ends in an explicit unknown outcome.'
)
assert 'await cancel(' not in finish[finish.index('let receiptSession'):], (
    'An unconfirmed receipt must not silently cancel the server attempt.'
)
assert 'NativeYouTubeConnectionService.connect' not in finish and 'start_campaign_post' not in finish, (
    'Receipt recovery cannot silently launch another authorization.'
)
assert 'readSelectionReceipt(' in resume
assert 'guard authorization.expectedConnectionID == nil else { return .completionUnconfirmed }' in resume
assert 'select_channel' not in resume and 'list_channels' not in resume.split('let options:', 1)[1]
connect_body = declaration(connection_service, 'private static func connect(\n        startRequest:')
assert 'canRecoverChannelOptions: startRequest.action == .standard' in connect_body, (
    'Campaign post access may verify the same attempt but must not broaden into general channel discovery.'
)
assert connect_body.index('EmailAuthService.recoveryIdentity(session) == expectedSession') < connect_body.index('requestClient.functions.invoke(')
assert 'EmailAuthService.activeRecoveryIdentity == expectedSession' in connect_body
assert 'case "cancelled": return .cancelled' in callback_policy_declaration or \
       '"cancelled"' in callback_policy_declaration, 'Callback policy must retain explicit cancellation.'

panel_connect = declaration(panel, '@MainActor\n    private func connect() async {')
assert 'else if result.confirmedConnectionID != nil || result == .completionUnconfirmed' in panel_connect and \
       'await refreshConnections(result, true)' in panel_connect, (
    'The account panel refreshes owner-scoped state after a confirmed or uncertain browser return.'
)
panel_restore = declaration(panel, '@MainActor\n    private func restoreAuthorization() async {')
assert 'resumeStandardAuthorization(expectedOwnerID: expectedOwnerID)' in panel_restore and \
       'await refreshConnections(result, false)' in panel_restore and \
       'await refreshConnections(result, true)' not in panel_restore, (
    'Passive setup recovery reloads saved accounts without triggering a provider refresh.'
)
calendar_enable = declaration(calendar, '@MainActor private func enablePostAccess(connectionID: UUID) async {')
assert 'case .connected(let confirmedConnectionID):' in calendar_enable and \
       'guard confirmedConnectionID == connectionID' in calendar_enable, (
    'Campaign post access accepts only the exact selected YouTube connection.'
)
assert 'case .completionUnconfirmed:' in calendar_enable and 'await reload()' in calendar_enable and \
       'return' in calendar_enable.split('case .completionUnconfirmed:', 1)[1].split('case .signInRequired:', 1)[0], (
    'An uncertain campaign authorization refreshes read-only state and exits before any link operation.'
)
assert 'youtubeChannelSelection = CreatorYouTubePostAccessSelection(' in calendar_enable
assert 'matching.count == 1' in calendar_enable, 'Campaign channel options must uniquely match the selected account.'

start = service.index('enum CreatorYouTubeConnectionStatusPolicy {')
open_brace = service.index('{', start)
depth = 0
for index in range(open_brace, len(service)):
    if service[index] == '{':
        depth += 1
    elif service[index] == '}':
        depth -= 1
        if depth == 0:
            policy = service[start:index + 1]
            break
else:
    raise AssertionError('Unclosed YouTube connection status policy')

retention_start = view.index('enum CreatorYouTubeConnectionStatusRetentionPolicy {')
retention_open_brace = view.index('{', retention_start)
depth = 0
for index in range(retention_open_brace, len(view)):
    if view[index] == '{':
        depth += 1
    elif view[index] == '}':
        depth -= 1
        if depth == 0:
            retention_policy = view[retention_start:index + 1]
            break
else:
    raise AssertionError('Unclosed YouTube connection status retention policy')

youtube = view.split('private struct CreatorYouTubePerformanceSection', 1)[1]
reload = youtube.split('private func reload(expectedOwnerID: UUID? = nil) async {', 1)[1]
reload = reload.split('\n    private func refresh(', 1)[0]
connection_lookup = reload.index('CampaignApplicationService.listCreatorConnections(')
status_assignment = reload.index('hasConnectedYouTubeAccount = connections.contains')
loaded_owner_assignment = reload.index('connectionStatusOwnerID = currentOwner')
report_lookup = reload.index('CreatorYouTubePerformanceService.load(expectedOwnerID: currentOwner)')
preservation_check = reload.index('CreatorYouTubeConnectionStatusRetentionPolicy.shouldPreserveAfterFailure(')
assert connection_lookup < status_assignment < loaded_owner_assignment < report_lookup < preservation_check, (
    'Bind linked-account status to the owner before loading reports and preserve it only after a later failure.'
)
assert 'CreatorYouTubeConnectionStatusPolicy.isConnected(' in reload
assert 'loadedOwnerID: connectionStatusOwnerID' in reload
assert 'expectedOwnerID: expectedOwner' in reload
assert 'activeOwnerID: activeOwner' in reload
assert '''if !preserveCachedAccounts {
                ownerID = nil
                accounts = []
                if !preserveConnectionStatus {
                    hasConnectedYouTubeAccount = false
                }
                expandedAccountIDs = []
            } else if !preserveConnectionStatus {
                hasConnectedYouTubeAccount = false
            }''' in reload, (
    'Clear cached reports without erasing a same-owner fetched connection status; clear it on other failures.'
)
assert 'CreatorYouTubePerformanceConnectionPanel' not in reload
assert 'CreatorYouTubeConnectionPanel(' in youtube
assert 'connectionStatus: hasConnectedYouTubeAccount ? .connected : .disconnected' in youtube, (
    'An empty report list must still pass the separately loaded connection status to the panel.'
)
assert 'if allowProviderRefresh, let connectionID = result.confirmedConnectionID,' in youtube and \
       'accounts.first(where: { $0.id == connectionID })' in youtube, (
    'Provider refresh requires opt-in from the active flow and the exact confirmed connection.'
)
assert 'static func isConnected(platform: String, state: String) -> Bool' in policy

output_path.write_text(
    'import Foundation\n\n'
    + callback_policy_declaration + '\n\n'
    + channel_candidate + '\n\n'
    + saved_authorization + '\n\n'
    + pending_selection + '\n\n'
    + connection_receipt + '\n\n'
    + complete_response + '\n\n'
    + policy + '\n\n'
    + retention_policy + '\n\n'
    + test_path.read_text() + '\n\n'
    + browser_test_path.read_text()
)
fixture = fixture_path.read_text()
fixture = fixture.replace(
    '<EXTRACTED_FINISH_AUTHORIZATION>',
    finish.replace('private static func finishAuthorization(', 'static func finishAuthorization(', 1)
    + '\n\n'
    + '@discardableResult\n' + cancel,
)
fixture = fixture.replace(
    '<EXTRACTED_AUTHORIZATION_RECOVERY>', '\n\n'.join(resume_helpers + [resume]),
)
fixture_output_path.write_text(
    'import Foundation\nimport CryptoKit\n\n'
    + callback_policy_declaration + '\n\n'
    + channel_candidate + '\n\n'
    + saved_authorization + '\n\n'
    + authorization_store + '\n\n'
    + pending_selection + '\n\n'
    + state_request + '\n\n'
    + selection_request + '\n\n'
    + channel_list_request + '\n\n'
    + channel_list_response + '\n\n'
    + connection_receipt + '\n\n'
    + complete_response + '\n\n'
    + cancel_acknowledgement + '\n\n'
    + function_error + '\n\n'
    + recovery_parameters + '\n\n'
    + recovery_options + '\n\n'
    + outcome + '\n\n'
    + fixture
)
PY

"$swift_compiler" \
  -parse-as-library \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/extracted.swift" \
  -o "$test_dir/youtube-connection-status-tests"
"$test_dir/youtube-connection-status-tests"

"$swift_compiler" \
  -parse-as-library \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/finish-module-cache" \
  "$test_dir/finish-fixture.swift" \
  -o "$test_dir/youtube-finish-authorization-tests"
"$test_dir/youtube-finish-authorization-tests"
