#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-profile-accounts.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

accounts_source="$repo_root/ios/Cosign/Sources/CreatorProfileAccountsView.swift"
profile_editor_source="$repo_root/ios/Cosign/Sources/ProfileEditorView.swift"
instagram_panel_source="$repo_root/ios/Cosign/Sources/NativeInstagramConnectionService.swift"
tiktok_panel_source="$repo_root/ios/Cosign/Sources/CreatorTikTokConnectionPanel.swift"
youtube_panel_source="$repo_root/ios/Cosign/Sources/CreatorYouTubeConnectionPanel.swift"
options_source="$repo_root/ios/Cosign/Sources/CreatorProfileOptions.swift"
service_source="$repo_root/ios/Cosign/Sources/CampaignApplicationService.swift"
native_tiktok_policy_source="$repo_root/ios/Cosign/Sources/NativeTikTokConnectionPolicy.swift"
model_source="$test_dir/CreatorAccountSettingsConnection.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$accounts_source" "$profile_editor_source" "$instagram_panel_source" "$tiktok_panel_source" "$youtube_panel_source" "$options_source" "$native_tiktok_policy_source"

python3 - "$accounts_source" "$service_source" "$model_source" "$profile_editor_source" "$native_tiktok_policy_source" "$instagram_panel_source" "$tiktok_panel_source" "$youtube_panel_source" <<'PY'
from pathlib import Path
import sys

accounts_path, service_path, output_path, editor_path, policy_path, instagram_path, tiktok_panel_path, youtube_panel_path = map(Path, sys.argv[1:])
accounts = accounts_path.read_text()
service = service_path.read_text()
editor = editor_path.read_text()
policy = policy_path.read_text().removeprefix("import Foundation\n")
instagram_panel = instagram_path.read_text()
tiktok_panel = tiktok_panel_path.read_text()
youtube_panel = youtube_panel_path.read_text()
onboarding = accounts_path.with_name('CreatorAccountsStepView.swift').read_text()
performance = accounts_path.with_name('CreatorPerformanceView.swift').read_text()

assert accounts.count('expectedOwnerID: actorUserID\n') >= 3
assert '.id(actorSession)' in accounts
assert onboarding.count('expectedOwnerID: draft.owner_user_id\n') == 3
assert onboarding.count('.id(draft.owner_user_id)') >= 3
assert 'targetConnectionID: targetConnectionID, expectedOwnerID: expectedOwnerID' in performance
assert 'connectionStatus: hasConnectedYouTubeAccount ? .connected : .disconnected,\n                    expectedOwnerID: ownerID' in performance
assert 'connectionStatus: connectionStatus,\n                expectedOwnerID: connectionStatusOwnerID' in performance

for name, panel in (("Instagram", instagram_panel), ("TikTok", tiktok_panel), ("YouTube", youtube_panel)):
    assert 'var connectionStatus: CreatorSocialConnectionStatus = .unavailable' in panel, \
        f"{name} connection panel must fail closed when no owner-scoped status is provided."
    action = panel[panel.index('private func connect() async {'):]
    outcome = f'Native{name}ConnectionService.connect(expectedOwnerID: expectedOwnerID)'
    assert 'let expectedOwnerID: UUID?' in panel
    assert ('.disabled(displayedSession == nil)' if name == "TikTok" else '.disabled(expectedOwnerID == nil)') in panel
    if name == "YouTube":
        assert action.index('identity.ownerID == expectedOwnerID') < action.index(outcome)
        assert action.index(outcome) < action.index('guard isCurrent(identity)') < action.index('outcome = result')
    elif name == "Instagram":
        assert action.index('identity.ownerID == expectedOwnerID') < action.index('NativeInstagramConnectionService.connect(')
        assert 'expectedOwnerID: expectedOwnerID, rememberForRecovery: true' in action
        assert action.index('NativeInstagramConnectionService.connect(') < action.index('EmailAuthService.activeRecoveryIdentity == identity') < action.index('outcome = result')
    else:
        tiktok_start = 'NativeTikTokConnectionService.connect(expectedOwnerID: identity.ownerID)'
        assert action.index('let identity = displayedSession, isCurrent(identity)') < action.index(tiktok_start)
        assert action.index(tiktok_start) < action.index('guard isCurrent(identity), operation?.id == attempt.id') < action.index('outcome = result')
    assert "@Environment(\\.colorScheme) private var colorScheme" in panel, \
        f"{name} connection panel must read the resolved system appearance."
    assert "appearance == .dark || (appearance == .system && colorScheme == .dark)" in panel, \
        f"{name} connection panel must render correctly when Appearance is set to System in dark mode."
    heading = panel[panel.index("private var headingTitle: String {"):]
    heading = heading[:heading.index("@ViewBuilder")]
    for title in (
        f'case .checking: return "Checking {name} status…"',
        f'case .unavailable: return "{name} status unavailable"',
        f'case .disconnected: return "Connect {name}"',
        f'case .connected: return "{name} connected"',
    ):
        assert title in heading, f"Missing {name} connection heading state: {title}"
    header = panel[panel.index("VStack(alignment: .leading, spacing: 3) {"):]
    header = header[:header.index("Spacer(minLength: 8)")]
    assert "if connectionStatus == .disconnected && !hasConnectedAccount {" in header, \
        f"{name} should show setup-only copy only after confirmed disconnection."
    assert f"Your {name} account is connected to Cosign." not in header, \
        f"{name} must not repeat the connected status in both heading and subtitle."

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

account_body = block(accounts, 'var body: some View {')
assert 'connectionPanels' in block(account_body, 'if deletionHoldOwnerID == nil {')
assert account_body.count('connectionPanels') == 1, 'Only the profile presentation may start provider connections.'
assert 'deletionConnectionsSection(snapshot.connections)' in block(account_body, 'if deletionHoldOwnerID != nil {')
assert 'connectionSection(snapshot.connections)' in account_body and 'noConnectionsPanel' in account_body
page_analytics = block(account_body, '.onAppear {')
assert page_analytics.index('guard deletionHoldOwnerID == nil,') < page_analytics.index('ProductAnalyticsService.recordPageView(')
assert accounts.count('ProductAnalyticsService.recordPageView(') == 1, 'Opening a deletion hold must not record a profile page view.'

back_button = block(accounts, 'private var backButton: some View {')
assert 'Button { dismiss() }' in back_button
assert 'deletionHoldOwnerID == nil ? "Back to profile" : "Back to Account & data"' in back_button
assert '"Returns to your Creator profile settings." : "Refreshes your deletion status."' in back_button
hold_connections = block(accounts, 'private func deletionConnectionsSection(')
assert 'ForEach(connections) { account in accountRow(account) }' in hold_connections
assert 'if connections.isEmpty {' in hold_connections and 'If the hold remains, contact support from Account & data.' in hold_connections
assert 'connections.contains(where: { !canDisconnectAccount($0) })' in hold_connections
assert 'For a connection without a Disconnect action, contact support from Account & data.' in hold_connections
assert all(control not in hold_connections for control in ('await save()', 'featureButton(', 'connectionPanels'))
row = block(accounts, 'private func accountRow(')
assert 'accountDetails(account)' in block(row, 'if deletionHoldOwnerID != nil || !account.canBeFeatured {')
disconnect_action = block(row, 'if canDisconnectAccount(account) {')
assert disconnect_action.index('let session = EmailAuthService.activeRecoveryIdentity') < \
       disconnect_action.index('pendingAccountDisconnection = CreatorAccountDisconnectionIntent(') < \
       disconnect_action.index('showingDisconnectConfirmation = true')
assert 'session.sessionID != nil, session.ownerID == actorUserID' in disconnect_action
assert 'connection: account, session: session, profileID: profileID' in disconnect_action
assert 'deletionHoldOwnerID == nil' in block(accounts, 'private var canSave: Bool {')
assert 'guard deletionHoldOwnerID == nil' in block(accounts, '@MainActor private func save() async {')

instagram_selection_guidance = block(
    instagram_panel,
    'if configured && !statusNeedsConfirmation {'
)
assert "Cosign reads profile and media; posting and private messages stay off." in instagram_selection_guidance and \
       '.accessibilityIdentifier("creator.instagram.account-selection-guidance")' in instagram_selection_guidance and \
       '.fixedSize(horizontal: false, vertical: true)' in instagram_selection_guidance, \
    "Explain Meta-side account selection and read-only access in a wrapping, identifiable disclosure."
instagram_status_confirmation = block(instagram_panel, "private var statusNeedsConfirmation: Bool {")
assert '!connectionStatus.isResolved && outcome != .connected' in instagram_status_confirmation, \
    "A successful Instagram callback should remain visibly connected while the owner-scoped status refresh is pending."
instagram_action_control = block(instagram_panel, "private var actionControl: some View {")
assert 'if statusNeedsConfirmation || outcome == .unavailable {' in instagram_action_control and \
       'Instagram sign-in is unavailable until Meta setup and provider access are ready.' in instagram_action_control, \
    "A provider-unavailable Instagram result must not leave an active sign-in action."
assert instagram_panel.count('Cosign requests the basic professional-account permission for ownership and current profile counters.') == 1 and \
       'if statusNeedsConfirmation || (outcome != nil && outcome != .connected)' in instagram_panel, \
    "Do not repeat the Instagram permission explanation in the resolved disconnected state."
instagram_action_label = block(instagram_panel, "private var actionLabel: some View {")
assert 'needsReconnect ? "Reconnect Instagram"' in instagram_action_label and \
       'restore read access' in instagram_selection_guidance and \
       '$0.platform == .instagram && $0.state == .permissionLimited' in accounts, \
    "Confirmed Instagram access loss must offer reconnect from Social accounts."
instagram_status_message = block(instagram_panel, "private var statusMessage: String {")
assert ': outcome == .unavailable ? "Sign-in unavailable"' in instagram_action_label and \
       ': outcome == .failed ? "Try again"' in instagram_action_label and \
       'Text(connecting ? "Opening Meta…"' in instagram_action_label and \
       'case .failed: "Instagram couldn’t be connected. Choose Try again to reopen sign-in."' in instagram_status_message, \
    "Instagram sign-in should name Meta and provide an actionable retry without exposing provider error details."
assert '.fixedSize(horizontal: false, vertical: true)' in instagram_action_label and \
       'if configured && !connecting && !statusNeedsConfirmation && outcome != .unavailable {' in instagram_action_label, \
    "Long Instagram action copy must wrap at accessibility sizes, and unavailable status must not show an external-action arrow."

empty_connections_panel = block(accounts, "private var noConnectionsPanel: some View {")
assert 'Task { await reloadLatestSettings() }' in empty_connections_panel and \
       '.accessibilityHint("Checks again for provider-verified accounts.")' in empty_connections_panel, \
    "Refresh account status must keep its read-only reload callback and explanatory hint."
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in empty_connections_panel and \
       '.contentShape(Rectangle())' in empty_connections_panel, \
    "Refresh account status must expose a full-width 44pt hit target."

youtube_channel_requirement = block(
    youtube_panel,
    'if connectionStatus == .disconnected && !hasConnectedAccount {\n                Text("Use a Google account that owns or manages a YouTube channel.")'
)
assert 'accessibilityIdentifier("creator.youtube.channel-access-requirement")' in youtube_channel_requirement, \
    "YouTube channel setup guidance must remain identifiable while disconnected."
youtube_action_label = block(youtube_panel, "private var actionLabel: some View {")
assert ': hasConnectedAccount ? "Add another channel"' in youtube_action_label and \
       ': "Connect YouTube")' in youtube_action_label and \
       'hasConnectedAccount ? "Adding channels is off" : "YouTube sign-in is off"' in youtube_action_label, \
    "A confirmed YouTube connection must not keep the disconnected Connect action label when adding channels is disabled."
assert '.fixedSize(horizontal: false, vertical: true)' in youtube_action_label and \
       'if configured && !connecting && !statusNeedsConfirmation {' in youtube_action_label, \
    "YouTube action text must wrap at accessibility sizes, and unresolved status must not show an external-action arrow."

tiktok_action_label = block(tiktok_panel, "private var actionLabel: some View {")
assert '.fixedSize(horizontal: false, vertical: true)' in tiktok_action_label and \
       'if configured && !connecting && !statusNeedsConfirmation {' in tiktok_action_label, \
    "TikTok action text must wrap at accessibility sizes, and unresolved status must not show an external-action arrow."

workspace_settings_start = editor.index('Text("Workspace settings")')
workspace_settings_end = editor.index('.tint(accent)', workspace_settings_start)
workspace_settings_label = editor[workspace_settings_start:workspace_settings_end]
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in workspace_settings_label and \
       '.contentShape(Rectangle())' in workspace_settings_label, \
    "Brand Workspace settings disclosure must expose a full-width 44pt hit target."
brand_profile_start = editor.index("struct BrandProfileEditorView: View {")
brand_profile = editor[brand_profile_start:]
brand_identity = block(brand_profile, "private var identitySection: some View {")
company_name_field = block(brand_identity, 'editorField("Company name") {')
assert 'axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal' in company_name_field and \
       '.lineLimit(dynamicTypeSize.isAccessibilitySize ? 2...4 : 1...1)' in company_name_field and \
       '.fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)' in company_name_field, \
    "Brand company names should expand only at accessibility sizes while preserving the standard one-line field."
assert '.textContentType(.organizationName)' in company_name_field and \
       '.submitLabel(.next)' in company_name_field and \
       '.onSubmit { focusedField = .handle }' in company_name_field, \
    "The expanding Brand company-name field must retain organization autofill and keyboard focus behavior."
website_field = block(brand_identity, 'editorField("Website (optional)") {')
assert 'axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal' in website_field and \
       '.lineLimit(dynamicTypeSize.isAccessibilitySize ? 2...6 : 1...1)' in website_field and \
       '.fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)' in website_field, \
    "Brand website values should expand only at accessibility sizes while preserving the standard one-line field."
assert '.keyboardType(.URL)' in website_field and \
       '.textInputAutocapitalization(.never)' in website_field and \
       '.submitLabel(.next)' in website_field and \
       '.onSubmit { focusedField = .yearsInBusiness }' in website_field, \
    "The expanding Brand website field must retain URL entry and next-field focus behavior."
clear_website_label = editor.index('.accessibilityLabel("Clear website")')
clear_website_start = editor.rfind('Button {', 0, clear_website_label)
clear_website = editor[clear_website_start:clear_website_label]
assert '.frame(width: 44, height: 44)' in clear_website and \
       'clearOptionalBrandString(\\.website)' in clear_website, \
    "Brand Clear website must retain its action and use a 44x44 hit target."

model = "import Foundation\n\n" + policy + "\n\n"
auth_policy = accounts_path.with_name('CosignBackend.swift').read_text().split('enum EmailRecoverySessionPolicy {', 1)[1]
model += "enum EmailRecoverySessionPolicy {\n" + block(auth_policy, "struct Identity: Codable, Hashable, Sendable {") + "\n}\n"
model += block(youtube_panel, "enum CreatorSocialConnectionStatus: Equatable {") + "\n\n"
model += block(service, "enum CosignSocialPlatform:") + "\n\n"
model += block(service, "enum CosignSocialConnectionState:") + "\n\n"
model += block(accounts, "struct CreatorAccountSettingsSnapshot:") + "\n"
model += block(accounts, "struct CreatorAccountSettingsConnection:") + "\n"
model += block(accounts, "enum CreatorAccountSettingsRequestContext {") + "\n"
model += block(accounts, "enum CreatorAccountDisconnectionState: Equatable {") + "\n"
model += block(accounts, "enum CreatorAccountSettingsSessionTransitionAction: Equatable {") + "\n"
model += block(accounts, "enum CreatorAccountSettingsSessionTransition {") + "\n"
model += block(accounts, "enum CreatorAccountPanelOutcomePolicy {") + "\n"
model += block(accounts, "enum CreatorAccountSettingsSocialStatusPolicy {") + "\n"
model += block(accounts, "enum CreatorAccountSettingsSessionPolicy {") + "\n"
Path(output_path).write_text(model)

for text in (
    'CosignWorkspacePageHeading(',
    'title: "Social accounts"',
    '.navigationBarBackButtonHidden(true)',
    '.tint(accent)',
    '"Only connected accounts with verified ownership can appear on your profile."',
    'section("Accounts")',
    'let eligibleConnections = connections.filter(\\.canBeFeatured)',
    'let ineligibleConnections = connections.filter { !$0.canBeFeatured }',
    'ForEach(eligibleConnections) { account in accountRow(account) }',
    'Text("Not eligible for public display")',
    'ForEach(ineligibleConnections) { account in accountRow(account) }',
    'Text("No connected accounts")',
    'Text("Only linked, provider-verified accounts can appear on your profile. Available connection options are shown above.")',
    'Label("Refresh account status", systemImage: "arrow.clockwise")',
    'Task { await reloadLatestSettings() }',
    'ViewThatFits(in: .horizontal)',
    'stackedAccountRow(account, selected: selected)',
    '.refreshable {',
    'guard phase == .ready else { return }',
    'await reloadLatestSettings()',
    'if !account.canBeFeatured',
    'account.canBeFeatured',
    'Toggle(isOn: selection)',
    'Text("Show on profile")',
    'Text(selected ? "Will appear after saving" : "Will be removed after saving")',
    '.disabled(locked || !account.canBeFeatured)',
    '.accessibilityHint("Changes take effect after you save account settings.")',
    'private var canSave: Bool',
    'CosignTheme.primaryActionForeground(isEnabled: canSave, isDark: dark)',
    'canSave ? CosignTheme.purple : (dark ? CosignTheme.darkSurface : CosignTheme.lightSelectionSurface)',
    '.disabled(!canSave)',
    'Label("\\(account.stateDescription) · \\(account.ownershipDescription)",',
    '.accessibilityLabel("\\(account.platformName), \\(displayHandle(account))")',
    '.accessibilityValue(accountAccessibilityValue(account))',
    'private func accountAccessibilityValue(_ account: CreatorAccountSettingsConnection) -> String',
    'return "\\(status) \\(availability)"',
    'return "\\(status) Eligible for your public profile."',
    'let (authClient, requestClient) = try sessionPinnedClients(',
    'try confirmSession(expectedSession, authClient: authClient)',
    'case ownerChanged',
    'Label(availability, systemImage: "eye.slash")',
    'if let availability = account.publicAvailabilityDescription',
    'return "Last synced \\(formatter.localizedString(for: date, relativeTo: .now))"',
    'CreatorAccountSettingsConnection.selectableFeaturedIDs(',
    'of \\(eligibleIDs.count) eligible accounts selected',
    'CreatorAccountSettingsRequestContext.accepts(',
    'CreatorAccountSettingsSessionTransition.action(',
    '.task { await watchAuthChanges() }',
    'client.auth.authStateChanges',
    'case .clearAndReload:',
    'case .clearAndRequireSignIn:',
    'isCurrentSettingsRequest(',
    'discardStaleSettingsRequest(',
    'newPhase == .active',
    'accessibilityHint("Reloads your account settings.")',
):
    assert text in accounts, f"Missing account-settings UX contract: {text}"

assert 'return account.disconnectionConfirmationMessage' in block(
    accounts, 'private var disconnectDialogMessage: String {'
), 'Disconnect confirmation must use the selected provider’s copy.'

instagram_status_change = block(instagram_panel, '.onChange(of: connectionStatus) { _, status in')
assert 'guard status.isResolved, outcome != .completionUnconfirmed else { return }' in instagram_status_change and \
       'outcome = nil' in instagram_status_change, \
    "Instagram must preserve saved setup recovery and let authoritative account reads clear stale feedback."
tiktok_status_change = block(tiktok_panel, '.onChange(of: connectionStatus) { _, status in')
assert 'guard status == .disconnected, !awaitingRecovery else { return }' in tiktok_status_change and \
       'outcome = nil' in tiktok_status_change, \
    "TikTok must preserve recovery through unknown status and clear ordinary feedback on confirmed disconnection."
assert 'if statusNeedsConfirmation {' in block(tiktok_panel, 'private var actionControl: some View {')
assert 'Refresh account status to connect' in tiktok_panel, \
    "TikTok must not offer OAuth before saved-account status is confirmed."

assert '.onChange(of: connectionStatus) { wasConnected, connectionStatus in' in youtube_panel
assert 'currentlyConnected: connectionStatus == .connected' in youtube_panel and \
       'hasSuccessfulConnectedOutcome: outcome?.confirmedConnectionID != nil' in youtube_panel, \
    "A successful YouTube result should clear only after an authoritative disconnected read."
assert 'if statusNeedsConfirmation {' in block(youtube_panel, 'private var actionControl: some View {')
assert 'Refresh account status to connect' in youtube_panel, \
    "YouTube must not offer a second OAuth flow before the saved-account status is confirmed."
social_status = block(accounts, "private func socialConnectionStatus(")
assert 'CreatorAccountSettingsSocialStatusPolicy.resolve(' in social_status and \
       'hasSnapshot: snapshot != nil && phase != .loading && phase != .failed' in social_status and \
       'hasFailed: phase == .failed' in social_status, \
    "A stale empty Social Accounts snapshot must not continue to offer Connect during or after a failed refresh."
youtube_channel_name = youtube_panel[
    youtube_panel.index('Text(channel.display_name)'):
    youtube_panel.index('Text("Channel ID · \\(channel.channel_id)")')
]
assert '@Environment(\\.dynamicTypeSize) private var dynamicTypeSize' in youtube_panel and \
    '.lineLimit(' not in youtube_channel_name and \
    '.fixedSize(horizontal: false, vertical: true)' in youtube_channel_name, \
    "YouTube channel names must wrap fully at every text size."
youtube_picker = block(youtube_panel, 'struct CreatorYouTubeChannelPickerSheet: View {')
assert 'selectedChannelID == nil || selectedChannelID == channel.id' in youtube_picker, \
    "Retry must preserve the exact channel when its selection is unconfirmed."
youtube_unconfirmed = block(youtube_picker, 'if result == .selectionUnconfirmed')
assert 'working = false' in youtube_unconfirmed and 'return' in youtube_unconfirmed, \
    "An unconfirmed selection must leave the picker open for retry."
for platform in ("tiktok", "instagram", "youtube"):
    assert f'connectionStatus: socialConnectionStatus(for: .{platform})' in accounts, \
        f"Social Accounts must resolve {platform} from the saved connection snapshot."
assert 'hasSnapshot: snapshot != nil' in accounts and \
    'isLoading: phase == .loading' in accounts, \
    "Social Accounts must distinguish an unresolved status lookup from a confirmed disconnection."
confirmation = block(accounts, '.confirmationDialog(')
assert 'let intent = pendingAccountDisconnection' in confirmation and 'await disconnectAccount(intent)' in confirmation
dispatch = block(accounts, '@MainActor private func disconnectAccount(')
assert dispatch.index('isCurrentDisconnectionIntent(intent)') < dispatch.index('beginConnectionMutation(intent)')
assert '$0.connection_id == connection.connection_id && $0.platform == connection.platform' in dispatch
assert 'canDisconnectAccount(currentConnection)' in dispatch
for action in ("disconnectTikTok", "disconnectInstagram", "disconnectYouTube"):
    disconnect = block(accounts, f"@MainActor private func {action}(")
    assert f'{action}(currentConnection, operation: operation)' in dispatch
    assert "case .unavailable, .failed:" in disconnect and \
           "await checkDisconnection(currentConnection, operation: operation)" in disconnect, \
        f"{action} must check the exact account's current status after an uncertain result."
    assert disconnect.index('currentConnection, expectedSession: operation.intent.session') < \
           disconnect.index('isCurrentConnectionMutation(operation)') < disconnect.index('switch outcome')
check = block(accounts, "@MainActor private func checkDisconnection(")
assert check.index("isCurrentConnectionMutation(operation)") < \
       check.index("nextReadGeneration: requestGeneration + 1") < \
       check.index("await reloadLatestSettings()")
assert 'session: operation.intent.session, profileID: operation.intent.profileID' in check
assert ".disconnect(" not in check and ".invoke(" not in check
feedback = block(accounts, "private var socialConnectionFeedback:")
assert "phase != .loading, requestGeneration >= check.nextReadGeneration" in feedback and \
       "actorUserID == check.session.ownerID, profileID == check.profileID" in feedback and \
       'EmailAuthService.activeRecoveryIdentity == check.session' in feedback
assert "phase == .failed ? nil : snapshot" in feedback
assert "requestGeneration == check.nextReadGeneration" in feedback and \
       "CreatorAccountDisconnectionState.matchesAcknowledgment(" in feedback, \
    "Provider receipt copy must be tied to the first verified matching snapshot."
assert ".disabled(connectionMutationInProgress)" in accounts
reconnect = block(accounts, '@MainActor private func reconnectYouTubeAccount(')
assert 'snapshot?.connection(matching: account)' in reconnect and 'current.canReconnectYouTube' in reconnect
assert 'connectionID: current.connection_id, expectedSession: session' in reconnect
assert reconnect.index('EmailAuthService.activeRecoveryIdentity == session') < reconnect.index('result.confirmedConnectionID == current.connection_id')
assert 'creator-account-reconnect.\\(account.connection_id.uuidString.lowercased())' in accounts
begin_disconnect = block(accounts, "@MainActor private func beginConnectionMutation(")
assert "phase != .loading, phase != .failed, phase != .saving" in begin_disconnect, (
    "An open confirmation must wait for a current settings read before dispatching a disconnect."
)
assert 'profileID != nil || deletionHoldOwnerID == intent.session.ownerID' in begin_disconnect
current_mutation = block(accounts, '@MainActor private func isCurrentConnectionMutation(')
assert 'operation.generation == connectionMutationGeneration' in current_mutation
assert 'isCurrentDisconnectionIntent(operation.intent)' in current_mutation
current_intent = block(accounts, '@MainActor private func isCurrentDisconnectionIntent(')
assert 'actorUserID == intent.session.ownerID && profileID == intent.profileID' in current_intent
assert 'EmailAuthService.activeRecoveryIdentity == intent.session' in current_intent
watch_auth = block(accounts, '@MainActor private func watchAuthChanges() async {')
assert 'EmailAuthService.activeRecoveryIdentity != disconnectionSession' in watch_auth
assert 'clearDisconnectionState()' in watch_auth
clear_disconnection = block(accounts, '@MainActor private func clearDisconnectionState()')
for marker in ('connectionMutationGeneration += 1', 'disconnectionCheck = nil',
               'pendingAccountDisconnection = nil', 'showingDisconnectConfirmation = false',
               'disconnectingConnectionID = nil'):
    assert marker in clear_disconnection

session_pinned_clients = accounts[
    accounts.index('private static func sessionPinnedClients('):
    accounts.index('private static func confirmSession(')
]
assert 'let authClient = try CosignBackend.client' in session_pinned_clients
assert 'expected: expectedSession, active: EmailAuthService.recoveryIdentity(session)' in session_pinned_clients
assert 'CosignBackend.client(\n            accessToken: session.accessToken,\n            session: requestSession\n        )' in session_pinned_clients, \
    'Account-settings RPCs must use the captured exact session on the isolated request client.'
assert session_pinned_clients.index('try confirmSession(expectedSession, authClient: authClient)') < session_pinned_clients.index('return (authClient, requestClient)')

load_start = accounts.index('    static func load(\n        profileID: UUID,\n        expectedSession: EmailRecoverySessionPolicy.Identity\n')
hold_load_start = accounts.index('    static func loadDeletionConnections(', load_start)
save_start = accounts.index('    static func save(\n        profileID: UUID,\n        expectedSession: EmailRecoverySessionPolicy.Identity,\n        attempt: PendingFeaturedAccountsSave')
client_helper_start = accounts.index('    private static func sessionPinnedClients(')
load_service = accounts[load_start:hold_load_start]
hold_load_service = accounts[hold_load_start:save_start]
save_service = accounts[save_start:client_helper_start]
assert 'requestClient\n            .rpc("get_my_creator_account_settings"' in load_service
assert 'requestClient.rpc("set_my_creator_featured_accounts"' in save_service
assert 'CosignBackend.client\n            .rpc("get_my_creator_account_settings"' not in load_service
assert 'CosignBackend.client.rpc("set_my_creator_featured_accounts"' not in save_service
assert 'CampaignApplicationService.listCreatorConnections(creatorUserID: expectedSession.ownerID)' in hold_load_service
for scoped_read in (load_service, hold_load_service, save_service):
    assert 'try confirmSession(expectedSession, authClient: authClient)' in scoped_read
assert 'profile_revision: nil' in hold_load_service and 'is_featured: false' in hold_load_service
assert 'connection_id: connection.id' in hold_load_service and 'state: connection.state' in hold_load_service
active_list = block(service, 'static func listCreatorConnections(')
assert active_list.index('ownerPinnedClients(') < active_list.index('.execute()')
assert 'expectedCreatorID: creatorUserID' in active_list
assert active_list.count('.eq("creator_user_id", value: creatorUserID.uuidString)') == active_list.count('.execute()') == 2
assert active_list.rindex('.execute()') < active_list.index('try verifyOwner(') < active_list.index('return rows')
assert 'rows.allSatisfy({ $0.creator_user_id == creatorUserID })' in active_list
settings_load = block(accounts, '@MainActor private func load(preservingSelection:')
owner_match = settings_load.index('if let deletionHoldOwnerID, ownerID != deletionHoldOwnerID {')
hold_branch = settings_load.index('if deletionHoldOwnerID != nil {', owner_match)
settings_publish = settings_load.index('snapshot = loaded')
assert 'clearAccountScopedSettings()' in block(settings_load, 'if let deletionHoldOwnerID, ownerID != deletionHoldOwnerID {')
hold_read = block(settings_load, 'if deletionHoldOwnerID != nil {')
assert 'id = nil' in hold_read and 'loadDeletionConnections(expectedSession: session)' in hold_read
assert 'OnboardingResumeService.creator()' not in hold_read and 'FeaturedAccountsAttemptStore' not in hold_read
profile_read = settings_load.index('profileID: resolvedID, expectedSession: session', hold_branch)
post_read_session_check = settings_load.index('guard isCurrentSettingsRequest(request, session: session)', profile_read)
assert owner_match < hold_branch < profile_read < post_read_session_check < settings_publish
assert 'try id.flatMap { try FeaturedAccountsAttemptStore.load(userID: ownerID, profileID: $0) }' in settings_load, \
    'A profile-less deletion hold must not recover a featured-accounts save.'
assert 'CreatorProfileAccountsView(appearance: appearance, profileID: profileID)' in editor
save_view = block(accounts, '@MainActor private func performSave(')
assert 'profileID: profileID, expectedSession: session, attempt: attempt' in save_view
assert save_view.index('guard isCurrentSettingsRequest(request, session: session)', save_view.index('CreatorAccountSettingsService.save(')) < save_view.index('FeaturedAccountsAttemptStore.clear(')
assert 'guard request == requestGeneration else { return }' in block(accounts, '@MainActor private func discardStaleSettingsRequest(')

for unsupported_action in ('Button("Connect account"', 'Button("Verify ownership"', 'Button("Disconnect"'):
    assert unsupported_action not in accounts, f"Unavailable social action must stay disabled: {unsupported_action}"

assert 'Label("Choose accounts shown on profile", systemImage: "checkmark.seal")' in editor
assert 'accessibilityIdentifier("creator-profile.public-accounts")' in editor
assert 'accessibilityHint("Choose connected, verified social accounts to show on your public profile.")' in editor
work_example_field = block(editor, 'private func workExampleField(_ index: Int) -> some View {')
assert 'axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal' in work_example_field and \
       '.lineLimit(dynamicTypeSize.isAccessibilitySize ? 2...6 : 1...1)' in work_example_field and \
       '.fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)' in work_example_field, \
    "Profile work-example URLs should expand at accessibility sizes while retaining one-line standard fields."
assert '.accessibilityLabel("Work example link \\(index + 1)")' in work_example_field and \
       '.keyboardType(.URL)' in work_example_field and \
       '.textInputAutocapitalization(.never)' in work_example_field, \
    "The expanding work-example field must retain its URL keyboard and accessible link label."

creator_save_controls = block(editor, "private var saveControls: some View {")
profile_preview = block(creator_save_controls, "if profile != nil {")
assert '.buttonStyle(.plain)' in profile_preview and \
       '.foregroundStyle(accent)' in profile_preview and \
       'dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface' in profile_preview and \
       'Capsule().strokeBorder(borderColor, lineWidth: 1)' in profile_preview, \
    "The saved-profile preview must remain a neutral secondary action beside the purple Save button."
assert '.buttonStyle(.bordered)' not in profile_preview and '.tint(accent)' not in profile_preview, \
    "The full-width saved-profile preview must not use a second purple-tinted button surface."

assert "Mock" not in accounts and "Demo" not in accounts
assert "verificationAndStateDescription" not in accounts, "Provider state and ownership must remain separately sourced."
print("Creator account settings presentation contracts passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$model_source" \
    "$repo_root/ios/tests/creator-profile-accounts/CreatorAccountSettingsTests.swift" \
    -o "$test_dir/creator-account-settings-tests"
"$test_dir/creator-account-settings-tests"
sh "$repo_root/ios/tests/creator-profile-accounts/test-disconnect-session.sh"
sh "$repo_root/ios/tests/creator-profile-accounts/test-account-settings-session.sh"
