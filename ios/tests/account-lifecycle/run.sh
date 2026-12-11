#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-account-lifecycle.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/AccountLifecycleView.swift"
team_service_source="$repo_root/ios/Cosign/Sources/BrandTeamMembersService.swift"
deal_service_source="$repo_root/ios/Cosign/Sources/CreatorDealsService.swift"
staff_review_source="$repo_root/ios/Cosign/Sources/StaffAccountDeletionReviewView.swift"
test_source="$test_dir/AccountLifecycleIdentityTests.swift"
{
    printf '%s\n' 'import Foundation'
    printf '%s\n' 'import Security'
    cat "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift"
    sed -n '/^struct AccountPolicyLink: Identifiable {/,/^}/p' "$view_source"
    sed -n '/^private enum AccountLifecycleIdentityPolicy {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^struct AccountDataPreparedExport: Equatable {/,/^}/p' "$view_source"
    sed -n '/^struct AccountDataExportShare: Identifiable, Equatable {/,/^}/p' "$view_source"
    sed -n '/^enum AccountLifecycleAuthContextPolicy {/,/^}/p' "$view_source"
    sed -n '/^enum AccountLifecycleActionRequestPolicy {/,/^}/p' "$view_source"
    sed -n '/^private enum AccountLifecycleBackendPolicy {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private enum AccountLifecycleStatusLoadPolicy {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private struct AccountLifecyclePreflight: Decodable {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^struct CreatorDealCursor: Equatable {/,/^}/p; /^enum CreatorDealsError: Error {/,/^}/p; /^enum CreatorDealPageRules {/,/^}/p' \
        "$deal_service_source"
    sed -n '/^private struct AccountDeletionDealHold: Decodable, Identifiable {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^struct BrandOwnedWorkspace: Decodable, Identifiable {/,/^}/p' "$team_service_source"
    sed -n '/^private struct AccountLifecycleCancellationPolicy: Decodable, Equatable {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private struct AccountLifecyclePolicyCheck: Decodable, Identifiable {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private struct AccountLifecycleStatus: Decodable {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private enum AccountLifecycleConfirmationPolicy {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private enum AccountLifecycleReauthenticationRequestPolicy {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private enum AccountLifecycleServiceError: /,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private enum StaffAccountDeletionReviewError: /,/^}/p' \
        "$staff_review_source" | sed 's/^private //'
    sed -n '/^private enum AccountLifecycleDeletionRequestStatus: /,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private enum AccountLifecycleAppleRevocationHelp {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private struct AccountLifecycleDeletionRequest: /,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^    private func parseLifecycleDate(/,/^    }/p' \
        "$view_source" | sed '1s/^    private //'
    sed -n '/^private struct AccountLifecyclePolicyConfirmationParameters: /,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^enum AccountDataExportFileStore {/,/^}/p' "$view_source"
    sed -n '/^private enum AccountLifecycleRequestKind: /,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private struct AccountLifecycleRequestAttempt: /,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private enum AccountLifecycleRequestAttemptStoreError: /,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private enum AccountLifecycleRequestAttemptStore {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    cat "$repo_root/ios/tests/account-lifecycle/AccountLifecycleIdentityTests.swift"
} > "$test_source"

python3 - "$view_source" "$staff_review_source" "$repo_root/ios/Cosign/Sources/EmailAuthPreviewView.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
staff_review_source = Path(sys.argv[2]).read_text()
email_auth_source = Path(sys.argv[3]).read_text()
repo_root = Path(sys.argv[1]).resolve().parents[3]
ui_test_source = (repo_root / "ios/Cosign/UITests/NativeOnboardingFlowUITests.swift").read_text()
creator_export_start = ui_test_source.index("func testStagingCreatorCanPrepareAccountExport()")
creator_export_end = ui_test_source.find("\n    @MainActor\n    func ", creator_export_start)
if creator_export_end < 0:
    creator_export_end = len(ui_test_source)
creator_export_flow = ui_test_source[creator_export_start:creator_export_end]
assert '"-cosign.skipCreatorLoginRewardForUITests"' in creator_export_flow, \
    "Creator export acceptance must not claim a login reward while using Staging."
assert 'app.buttons["Not Now"]' in creator_export_flow, \
    "Creator export acceptance must dismiss the system password-save sheet without storing the QA password."
assert 'app.buttons["creator-office.account-data"]' in creator_export_flow and \
       'waitForWorkspaceRoute("Office", in: app, timeout: 15)' in creator_export_flow and \
       'app.scrollViews["creator-office-scroll-view"]' in creator_export_flow and \
       'accountSettings.frame.maxY >= officeDock.frame.minY' in creator_export_flow, \
    "Creator export acceptance must wait for Office and bring its account-data row above the fixed dock before tapping."
brand_export_start = ui_test_source.index(
    "func testStagingBrandCanPrepareAccountExportAndReadDeletionHoldWithoutSendingEmail()"
)
brand_export_end = ui_test_source.find("\n    @MainActor\n    func ", brand_export_start)
if brand_export_end < 0:
    brand_export_end = len(ui_test_source)
brand_export_flow = ui_test_source[brand_export_start:brand_export_end]
assert 'app.scrollViews["account-lifecycle.scroll-view"]' in brand_export_flow, \
    "Brand export acceptance must use the Account and data scroll container above its source route."
brand_account_entry_start = ui_test_source.index('private func openStagingBrandAccountData(')
brand_account_entry_end = ui_test_source.index('\n    }', brand_account_entry_start)
brand_account_entry = ui_test_source[brand_account_entry_start:brand_account_entry_end]
assert 'openStagingBrandAccountData(credentials)' in brand_export_flow and \
       'app.scrollViews["brand-profile.scroll-view"]' in brand_account_entry and \
       'frame.maxY + 16 < visibleBottom' in brand_account_entry and \
       'guard revealInProfile(workspaceSettings)' in brand_account_entry and \
       'guard revealInProfile(accountDataEntry)' in brand_account_entry and \
       'dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15)' in brand_account_entry, \
    "Brand export acceptance must target the profile scroll, clear the dock, and dismiss the password-save prompt."
assert 'Staging Brand Account Export Ready' in brand_export_flow and \
       'Staging Brand Account Export Share Sheet' in brand_export_flow, \
    "Brand export acceptance must retain the generated JSON and system share-sheet screenshots."
assert 'Button("Download my data")' not in source
assert ': "Download my data")' in source
assert '.sheet(item: $exportShare) { share in' in source and 'filename: share.export.fileURL.lastPathComponent' in source
assert '.accessibilityIdentifier("account-lifecycle.scroll-view")' in source, \
    "The Account and data route must expose a stable scroll container distinct from the underlying Desk page."
assert 'controller.completionWithItemsHandler = { _, completed, _, _ in' in source
assert '.accessibilityIdentifier("settings-export-share")' in source
assert 'Text(exportInProgress ? "Preparing…" : "Prepare a fresh export")' in source
fresh_export_id = source.index('.accessibilityIdentifier("settings-export-refresh")')
fresh_export_start = source.rfind('Button {', 0, fresh_export_id)
fresh_export_button = source[fresh_export_start:fresh_export_id]
assert '.frame(maxWidth: .infinity, minHeight: 44)' in fresh_export_button and \
       '.contentShape(Rectangle())' in fresh_export_button, \
    'Prepare a fresh export must retain its stable identifier and a reliable 44pt target.'
assert '.onDisappear {\n            if exportShare == nil {\n                invalidateExportContext(preservingRetry: true)\n            }\n            invalidateLifecycleStatusContext()\n            if exportRetryAvailable {' in source
assert "exportErrorMessage = \"Export didn't finish. You can retry to continue.\"" in source
deletion_section = source[source.index('dataRequestTitle("Account deletion")'):source.index('dataRequestTitle("Data export")')]
assert 'exportSuccessMessage' not in deletion_section
assert 'exportErrorMessage' not in deletion_section
staff_review_gate = source[
    source.index('private var deletionStaffReviewAcknowledgement:'):
    source.index('private var deletionStatusDescription:')
]
assert 'accountLifecycleIsEnabled, accountLookupFinished, !accountLookupFailed' in staff_review_gate
assert 'activeOwnerID == currentAccountUserID else { return nil }' in staff_review_gate
assert 'lifecycleStatus?.request?.staffReviewAcknowledgement(parsedBy: parseLifecycleDate)' in staff_review_gate, \
    "Only an acknowledgement on the signed-in owner's current request may be displayed."
staff_review_row = deletion_section[
    deletion_section.index('if let acknowledgedAt = deletionStaffReviewAcknowledgement {'):
    deletion_section.index('.accessibilityIdentifier("settings-deletion-staff-review")')
]
assert r'Text("Staff read this request on \(acknowledgedAt.formatted(date: .long, time: .shortened)).")' in staff_review_row
assert '.fixedSize(horizontal: false, vertical: true)' in staff_review_row
assert 'Button(' not in staff_review_row and 'Task {' not in staff_review_row, \
    "The acknowledgement should only display a timestamp."
deletion_status_detail = source[
    source.index('private var deletionStatusDescription:'):
    source.index('private var deletionRequestCanBeCancelled:')
]
review_pending = deletion_status_detail[deletion_status_detail.index('if lifecycleStatus?.durationDecisionPending == true {'):]
assert review_pending.index('if deletionStaffReviewAcknowledgement != nil {') < \
       review_pending.index('Your account remains active and you can cancel this request.') < \
       review_pending.index('Your request is awaiting staff review.'), \
    "A staff acknowledgement replaces the awaiting-review copy while the pending policy and cancellation remain."
cancel_availability = source[
    source.index('private var deletionRequestCanBeCancelled:'):
    source.index('private var deletionRequestCanBeStarted:')
]
assert 'if let canCancel = request.can_cancel { return canCancel }' in cancel_availability
assert 'case .confirmedPendingReview:\n            return true' in cancel_availability
assert 'staffReviewAcknowledgement' not in cancel_availability and 'staff_review_acknowledged_at' not in cancel_availability
assert 'if deletionRequestCanBeCancelled {' in deletion_section and \
       'Task { await cancelAccountDeletion() }' in deletion_section and \
       '.accessibilityIdentifier("settings-deletion-cancel")' in deletion_section, \
    "Confirmed requests must keep the independently gated cancellation action."
export_section = source[source.index('dataRequestTitle("Data export")'):source.index('DisclosureGroup {', source.index('dataRequestTitle("Data export")'))]
assert '.accessibilityIdentifier("settings-export-status")' in export_section
assert '.accessibilityIdentifier("settings-export-error")' in export_section
assert 'guard request == exportGeneration else {' in source
assert 'private func invalidateExportContext(preservingRetry: Bool = false)' in source
export_invalidation = source[source.index('private func invalidateExportContext('):source.index('private func invalidateLifecycleStatusContext()')]
assert 'let shouldOfferRetry = preservingRetry && exportInProgress' in export_invalidation
assert 'exportInProgress = false' in export_invalidation
assert 'exportRetryAvailable = shouldOfferRetry' in export_invalidation
assert 'AccountDataExportFileStore.remove(preparedExport?.fileURL)' in source
assert 'AccountDataExportFileStore.remove(generatedURL)' in source
assert 'AccountDataExportFileStore.removeExpiredExports(' in source
assert 'olderThan: Date().addingTimeInterval(-24 * 60 * 60)' in source
assert 'try data.write(to: url, options: .atomic)' in source
assert '#if os(iOS)\n            try FileManager.default.setAttributes(\n                [.protectionKey: FileProtectionType.completeUnlessOpen],' in source
assert 'AccountLifecycleRequestAttemptStore.loadOrCreate(' in source
assert 'requestID: requestID, accessToken: accessToken' in source
assert 'static func loadStatus(accessToken: String)' in source
assert 'static func exportAccountData(requestID: UUID, accessToken: String)' in source
export_flow_start = source.index('@MainActor\n    private func exportAccountData()')
export_flow_end = source.index('@MainActor\n    private func openExportShare()', export_flow_start)
export_flow = source[export_flow_start:export_flow_end]
assert 'exportSuccessMessage = "Export ready. Choose Save to Files or another option from the share sheet."' in export_flow
assert 'exportErrorMessage = lifecycleMessage(for: error)' in export_flow
assert 'lifecycleSuccessMessage = "Export ready.' not in export_flow
assert 'lifecycleErrorMessage = lifecycleMessage(for: error)' not in export_flow
assert 'try CosignBackend.client(accessToken: accessToken)' in source
share_gate = source[export_flow_end:source.index('private func authSessionRejected(')]
auth_check = share_gate.index('try await client.auth.user(jwt: session.accessToken)')
credential_check = share_gate.index('activeSession?.accessToken == session.accessToken', auth_check)
authorize = share_gate.index('exportShare = AccountDataExportShare(')
assert auth_check < credential_check < authorize
assert 'preparedExport == prepared' in share_gate[auth_check:authorize]
assert 'prepared.belongsTo(userID: verifiedUser.id' in share_gate[auth_check:authorize]
assert 'Task { await openExportShare() }' in export_section
assert 'loadData: { try await loadExportShareData(share) }' in source
sheet = source[source.index('private struct AccountDataExportActivitySheet:'):source.index('private struct AccountLifecycleReauthenticationSheet:')]
assert 'DeferredShareItemProvider.make(filename: filename, contentType: .json, loadData: loadData)' in sheet
assert 'UIActivityItemsConfiguration(itemProviders: [provider])' in sheet and 'fileURL' not in sheet
share_access = source[source.index('private func mayProvideExport('):source.index('private func invalidateExportContext(')]
assert 'scenePhase != .background' in share_access
assert 'credential: session.map { exportCredential($0.accessToken) }' in share_access
first_check = share_access.index('guard mayProvideExport(share)')
backend_check = share_access.index('client.auth.user(jwt: session.accessToken)', first_check)
second_check = share_access.index('guard mayProvideExport(share)', backend_check)
read_file = share_access.index('Data(contentsOf: share.export.fileURL)', second_check)
assert backend_check < share_access.index('try Task.checkCancellation()', backend_check) < second_check
assert share_access.index('share.export.belongsTo(userID: verifiedUser.id, email: verifiedUser.email)') < read_file
assert 'finishExportShare(share, outcome: .verificationChanged)' in share_access
assert 'finishExportShare(share, outcome: outcome)' in source
assert '.onDisappear { finishExportShare(share, outcome: .cancelled) }' in source
completion = source[source.index('private func finishExportShare(_ share:'):source.index('private func lifecycleAccessToken(')]
assert completion.index('share.mayFinish(') < completion.index('exportShare = nil')
assert 'preparedExport?.fileURL != share.export.fileURL' in completion
assert 'AccountDataExportFileStore.write(data, fileID: UUID())' in source
assert 'return session.accessToken' in source
assert 'AccountLifecycleRequestAttemptStore.clear(' in source
assert 'static let confirmationPhrase = "DELETE MY COSIGN ACCOUNT"' in source
assert 'lifecycleSuccessMessage = "Confirmed. \\(deletionStatusDescription)"' in source
assert 'Your request is awaiting staff review. The cancellation period still needs an owner decision. Your account stays active.' in source
confirmation_field_start = source.index('TextField("Confirmation phrase", text: $deletionConfirmation)')
confirmation_button_start = source.index('.accessibilityIdentifier("settings-deletion-confirm")')
confirmation_field = source[confirmation_field_start:confirmation_button_start]
assert 'Text("Type \\(AccountLifecycleService.confirmationPhrase) exactly to confirm.")' in source and \
       '.fixedSize(horizontal: false, vertical: true)' in source[source.index('Text("Type \\(AccountLifecycleService.confirmationPhrase) exactly to confirm.")'):confirmation_field_start], \
    'The full deletion confirmation phrase must remain visibly readable above the field at accessibility sizes.'
assert 'TextField("Confirmation phrase", text: $deletionConfirmation)' in source, \
    'Keep the confirmation field placeholder short enough to fit at accessibility sizes.'
assert '.accessibilityLabel("Deletion request confirmation")' in confirmation_field
assert '.focused($deletionConfirmationIsFocused)' in confirmation_field
assert '.submitLabel(.done)' in confirmation_field
assert '.onSubmit { deletionConfirmationIsFocused = false }' in confirmation_field, \
    'The keyboard Done action must dismiss confirmation input without submitting a request.'
assert '.scrollDismissesKeyboard(.interactively)' in source
assert '.accessibilityHint(canConfirmDeletionRequest' in confirmation_field
assert 'deletionConfirmationDescription' in confirmation_field
assert 'After you confirm, your reversible request goes to staff review. The cancellation period still needs an owner decision. Your account stays active.' in source
assert 'deletionConfirmationUnavailableDescription' in confirmation_field
confirmation_button = source[confirmation_button_start:confirmation_button_start + 650]
assert '.accessibilityHint(canConfirmDeletionRequest' in confirmation_button
assert 'deletionConfirmationDescription' in confirmation_button
assert 'deletionConfirmationUnavailableDescription' in confirmation_button
assert 'The cancellation period is pending an owner decision. This unconfirmed request can be cancelled, and your account remains active.' in source

manual_refresh_start = source.index('Button("Refresh status")')
manual_refresh_end = source.index('.accessibilityIdentifier("settings-deletion-refresh")', manual_refresh_start)
manual_refresh = source[manual_refresh_start:manual_refresh_end]
assert 'Task { await loadLifecycleStatus() }' in manual_refresh
assert '.disabled(lifecycleLoading || lifecycleActionInProgress)' in manual_refresh
assert 'preflight' not in manual_refresh and 'canConfirmDeletionRequest' not in manual_refresh, \
    'A held or missing preflight must still allow manual refresh when no action is running.'
assert 'The approved cancellation policy couldn’t be verified. Refresh status before confirming. You can still cancel this request.' in source
assert 'Your request is awaiting staff review. The cancellation period still needs an owner decision. Your account stays active.' in source
assert 'Your request is on hold. To proceed under the current cancellation policy, cancel this request and start again.' in source
assert 'approved 30-day cancellation window' not in source
assert 'No cancellation period has been approved' not in source
assert 'the cancellation period has not been approved' not in source
assert 'No deletion date has been set.' not in source
assert 'No deletion date or cancellation period has been set.' not in source
assert 'private enum AccountLifecycleDeletionRequestStatus: Equatable, Decodable' in source
assert 'private struct AccountLifecycleDeletionRequest: Decodable, Identifiable' in source
assert 'Request status is unavailable. Refresh before continuing.' in source
assert 'Request status is unavailable. Retry before starting a new request.' in source
assert 'Button("Refresh status")' in source
assert 'request.status == "requested"' not in source
assert 'request.status == "confirmed_pending_review"' not in source
for function_start, service_call in (
    ('private func requestAccountDeletion()', 'AccountLifecycleService.requestDeletion('),
    ('private func confirmAccountDeletion()', 'AccountLifecycleService.confirmDeletion('),
    ('private func cancelAccountDeletion()', 'AccountLifecycleService.cancelDeletion('),
    ('private func exportAccountData()', 'AccountLifecycleService.exportAccountData('),
):
    start = source.index(function_start)
    end = source.index('\n    @MainActor', start + len(function_start))
    flow = source[start:end]
    token = flow.index('let accessToken = try await lifecycleAccessToken(')
    call = flow.index(service_call)
    verify = flow.index('try await verifyLifecycleAccount(', call)
    assert token < call < verify
    assert 'accessToken: accessToken' in flow[call:verify], \
        f'{function_start} must use the initiating session token for its RPC.'
    assert 'isCurrentLifecycleAction(' in flow[call:verify] or 'request == exportGeneration' in flow[call:verify], \
        f'{function_start} must reject a response after its owner context changes.'
assert 'guard AccountLifecycleBackendPolicy.isEnabledForCurrentBundle,' in source
assert 'private var accountLifecycleIsEnabled: Bool' in source
assert 'Account deletion requests aren’t enabled here. Your account remains active.' in source
assert 'Data export isn’t enabled here. Your account data is unchanged.' in source
assert 'if accountLifecycleIsEnabled, let lifecycleErrorMessage {' in source
assert 'if accountLifecycleIsEnabled {' in source
ownership_hold_start = source.index('private var hasBrandOwnershipHold:')
ownership_load_start = source.index('private var deletionOwnershipLoadID:', ownership_hold_start)
ownership_links_start = source.index('private var deletionOwnershipLinksAreCurrent:', ownership_load_start)
ownership_hold_gate = source[ownership_hold_start:ownership_load_start]
assert 'accountLifecycleIsEnabled && brandTeamRouteAvailable' in ownership_hold_gate
assert '(lifecycleStatus?.preflight?.workspace_ownership_transfer_count ?? 0) > 0' in ownership_hold_gate
assert 'if hasBrandOwnershipHold {\n                    deletionOwnershipActions' in source, \
    'Keep known ownership rows visible while the same account refreshes its hold.'
ownership_load_gate = source[ownership_load_start:ownership_links_start]
for requirement in (
    'hasBrandOwnershipHold', '!lifecycleLoading',
    'accountLookupFinished', '!accountLookupFailed', 'currentAccountUserID != nil',
    'return lifecycleStatusGeneration',
):
    assert requirement in ownership_load_gate, f"Missing Brand ownership lookup gate: {requirement}"
ownership_link_gate = source[ownership_links_start:source.index('private var deletionConfirmationMode:', ownership_links_start)]
assert 'guard let request = deletionOwnershipLoadID else { return false }' in ownership_link_gate
assert 'return loadedDeletionOwnershipGeneration == request' in ownership_link_gate, \
    'A cached row may open Team only after the current status generation has loaded its ownership list.'
assert '.task(id: deletionOwnershipLoadID) { await loadDeletionOwnershipWorkspaces() }' in source
ownership_loader = source[source.index('private func loadDeletionOwnershipWorkspaces()'):source.index('private func watchAuthChanges()')]
ownership_read = ownership_loader.index('loadOwnedWorkspaces(expectedActorID: ownerID)')
ownership_apply = ownership_loader.index('deletionOwnershipWorkspaces = workspaces')
ownership_stamp = ownership_loader.index('loadedDeletionOwnershipGeneration = request')
assert ownership_apply < ownership_stamp
assert '?? []' in ownership_loader[ownership_read:ownership_apply], 'A failed verification must clear the cached ownership rows.'
assert 'let request = deletionOwnershipLoadID, let ownerID = currentAccountUserID' in ownership_loader[:ownership_read]
for requirement in ('!Task.isCancelled', 'request == deletionOwnershipLoadID', 'currentAccountUserID == ownerID',
                    'CosignBackend.client.auth.currentSession?.user.id) == ownerID'):
    assert requirement in ownership_loader[ownership_read:ownership_apply], f"Missing Brand ownership result guard: {requirement}"
ownership_action = source[source.index('private var deletionOwnershipActions:'):source.index('private func loadDeletionOwnershipWorkspaces()')]
assert 'ForEach(deletionOwnershipWorkspaces) { workspace in' in ownership_action
ownership_route_assignment = ownership_action.index('deletionHoldRoute = .brandTeam(workspaceID: workspace.id, actorID: actorID)')
assert 'guard deletionOwnershipLinksAreCurrent, let actorID = currentAccountUserID' in ownership_action[:ownership_route_assignment]
assert 'CosignBackend.client.auth.currentSession?.user.id) == actorID' in ownership_action[:ownership_route_assignment]
assert '.disabled(!deletionOwnershipLinksAreCurrent)' in ownership_action
assert 'settings-deletion-owner-workspace.\\(workspace.id.uuidString.lowercased())' in ownership_action
assert 'Button("Get help with Brand ownership") { showingSupport = true }' in ownership_action
hold_route = source[source.index('private enum AccountDeletionHoldRoute:'):source.index('private struct AccountLifecycleStatus:')]
assert 'case brandTeam(workspaceID: UUID, actorID: UUID)' in hold_route
assert 'case dealHolds(actorID: UUID)' in hold_route
assert 'case socialAccounts(actorID: UUID)' in hold_route and 'var id: Self { self }' in hold_route
assert 'case supportCases(actorID: UUID)' in hold_route
hold_sheet = source[source.index('.sheet(item: $deletionHoldRoute'):source.index('.sheet(item: $exportShare')]
assert 'onDismiss:' in hold_sheet and 'Task { await loadLifecycleStatus() }' in hold_sheet
assert 'case .brandTeam(let workspaceID, let actorID):' in hold_sheet
assert 'BrandTeamMembersView(workspaceID: workspaceID, appearance: appearance, expectedActorID: actorID)' in hold_sheet
assert 'AccountDeletionDealHoldsView(ownerID: actorID)' in hold_sheet
assert 'case .socialAccounts(let actorID):' in hold_sheet
assert 'CreatorProfileAccountsView(appearance: appearance, deletionHoldOwnerID: actorID)' in hold_sheet
support_sheet = hold_sheet[hold_sheet.index('case .supportCases(let actorID):'):]
assert 'NavigationStack {' in support_sheet
assert 'appearance: appearance, linkedOwnerID: actorID, showsOpenCasesOnly: true' in support_sheet
assert 'Button("Done") { deletionHoldRoute = nil }' in support_sheet
deal_holds_start = source.index('private enum AccountDeletionDealHoldService {')
deal_holds_end = source.index('private struct AccountDataExportActivitySheet:')
deal_holds = source[deal_holds_start:deal_holds_end]
deal_rpc = deal_holds.index('.rpc("list_my_account_deletion_deal_holds"')
assert deal_holds.index('session.user.id == ownerID') < deal_holds.index('client(accessToken: session.accessToken)') < deal_rpc
assert deal_rpc < deal_holds.index('client.auth.currentSession?.user.id == ownerID', deal_rpc) < \
       deal_holds.index('try AccountDeletionDealHold.validatePage(')
assert 'BrandAcceptedContractHandoffView(dealID: hold.id, workspaceID: workspaceID, expectedOwnerID: ownerID)' in deal_holds
assert 'CreatorDealWorkspaceView(dealID: hold.id, expectedOwnerID: ownerID)' in deal_holds
assert 'guard session?.user.id == ownerID else' in deal_holds and 'openedDeal = nil' in deal_holds
social_action_start = source.index('(lifecycleStatus?.preflight?.connected_social_account_count ?? 0) > 0')
support_preflight = source.index('(lifecycleStatus?.preflight?.unresolved_support_ticket_count ?? 0) > 0', social_action_start)
social_action_end = source.rfind('if accountLifecycleIsEnabled,', social_action_start, support_preflight)
social_action = source[source.rfind('if accountLifecycleIsEnabled,', 0, social_action_start):social_action_end]
social_route_assignment = social_action.index('deletionHoldRoute = .socialAccounts(actorID: actorID)')
for requirement in ('!lifecycleLoading', '!lifecycleActionInProgress', 'let actorID = currentAccountUserID',
                    'CosignBackend.client.auth.currentSession?.user.id) == actorID'):
    assert requirement in social_action[:social_route_assignment], f"Missing social hold action guard: {requirement}"
assert '.disabled(lifecycleLoading || lifecycleActionInProgress)' in social_action
assert '.accessibilityIdentifier("settings-deletion-social-accounts")' in social_action
assert 'Button("Get help with linked accounts") { showingSupport = true }' in social_action
assert '.accessibilityIdentifier("settings-deletion-social-help")' in social_action
assert 'NativeEmailAuthConfiguration.recoveryEnabled' not in social_action, \
    'Social hold support must remain reachable with email recovery enabled.'
support_action_end = source.index('if accountLifecycleIsEnabled, let unconfirmedCancellationRequestID', support_preflight)
support_action = source[social_action_end:support_action_end]
support_route_assignment = support_action.index('deletionHoldRoute = .supportCases(actorID: actorID)')
assert 'if accountLifecycleIsEnabled, SupportTicketsAvailability.ready,' in support_action, \
    'Offer the unresolved support route only where the case list can load.'
for requirement in ('!lifecycleLoading', '!lifecycleActionInProgress', 'let actorID = currentAccountUserID',
                    'CosignBackend.client.auth.currentSession?.user.id) == actorID'):
    assert requirement in support_action[:support_route_assignment], f"Missing open-case hold action guard: {requirement}"
assert '.disabled(lifecycleLoading || lifecycleActionInProgress)' in support_action
assert '.accessibilityIdentifier("settings-deletion-support-cases")' in support_action
assert '.sheet(isPresented: $showingSupport)' in source and 'SupportTicketsView(appearance: appearance)' in source
ownership_reset = source[source.index('private func invalidateLifecycleStatusContext()'):source.index('private func clearExportFile()')]
ownership_cache_reset = ('deletionOwnershipWorkspaces = []', 'loadedDeletionOwnershipGeneration = nil')
assert all(state in ownership_reset for state in (*ownership_cache_reset, 'lifecycleStatusGeneration += 1', 'deletionHoldRoute = nil'))
auth_reset = source[source.index('private func resetForAuthChange()'):source.index('private func loadCurrentAccount(')]
assert 'invalidateLifecycleStatusContext()' in auth_reset
status_loader = source[source.index('private func loadLifecycleStatus(afterAction '):source.index('private func requestAccountDeletion()')]
assert 'loadOwnedWorkspaces(' not in status_loader, 'Keep ownership reads independent of deletion status and cancellation.'
ownership_refresh = status_loader[status_loader.index('let expectedEmail = currentAccountEmail'):status_loader.index('let status = try await AccountLifecycleService.loadStatus(')]
assert 'lifecycleStatusGeneration += 1' in ownership_refresh and 'lifecycleLoading = true' in ownership_refresh
assert all(state not in ownership_refresh for state in ownership_cache_reset), \
    'Starting a status refresh must retain names while its new generation disables stale links.'
ownership_hold_resolved = status_loader[status_loader.index('if !hasBrandOwnershipHold {'):status_loader.index('unconfirmedCancellationRequestID = cancellationID')]
ownership_refresh_failed = status_loader.rsplit('} catch {', 1)[1]
for branch in (ownership_hold_resolved, ownership_refresh_failed):
    assert all(state in branch for state in ownership_cache_reset), 'Clear cached ownership names and generation when the hold is gone or status cannot be verified.'
assert status_loader.index('guard accountLifecycleIsEnabled else {') < status_loader.index('AccountLifecycleService.loadStatus(accessToken: accessToken)')
assert status_loader.index('let accessToken = try await lifecycleAccessToken(') < status_loader.index('AccountLifecycleService.loadStatus(accessToken: accessToken)')
for function_start in (
    'private func requestAccountDeletion()',
    'private func confirmAccountDeletion()',
    'private func cancelAccountDeletion()',
    'private func exportAccountData()',
):
    start = source.index(function_start)
    end = source.index('\n    @MainActor', start + len(function_start))
    assert 'guard accountLifecycleIsEnabled' in source[start:end], \
        f'{function_start} must fail closed when account lifecycle is unavailable.'
assert '.task { await watchAuthChanges() }' in source
assert 'resetForAuthChange()' in source
assert 'await loadCurrentAccount(expectedUserID: nextUserID)' in source
assert 'AccountLifecycleAuthContextPolicy.mayApplyAccountLookup(' in source
assert 'private func resetForAuthChange()' in source
assert 'invalidateExportContext()' in source[source.index('private func resetForAuthChange()'):source.index('private func loadCurrentAccount(')]
assert 'clearPasswordRecoveryStatus()' in source[source.index('private func resetForAuthChange()'):source.index('private func loadCurrentAccount(')]
assert 'client.functions.invoke("account-lifecycle"' not in source

policy_link_builder = source[source.index('struct AccountPolicyLink: Identifiable {'):
                             source.index('\nprivate enum AccountLifecycleActionError')]
for route in (
    'case privacy = "privacy"',
    'case terms = "terms"',
    'case communityGuidelines = "community-guidelines"',
    'case accountDeletion = "account-deletion"',
):
    assert route in policy_link_builder, f'Missing shared public-policy route: {route}'
assert 'Bundle.main.object(forInfoDictionaryKey: "COSIGN_SITE_ORIGIN") as? String' in policy_link_builder
for validation in (
    'components.scheme?.lowercased() == "https"',
    'let host = components.host, !host.isEmpty',
    'components.user == nil', 'components.password == nil',
    'components.path.isEmpty || components.path == "/"',
    'components.query == nil', 'components.fragment == nil',
):
    assert validation in policy_link_builder, f'Policy links must validate configured site origin: {validation}'
assert 'route.path = "/\\(page.rawValue)"' in policy_link_builder and \
       'return route.url.map { Self(id: page, url: $0) }' in policy_link_builder, \
    'Policy URLs must be generated from the exact route enum and configured origin.'
email_policy_start = email_auth_source.index('@ViewBuilder private var policyLinks: some View {')
email_policy_end = email_auth_source.index('private var recoveryIntro: String?', email_policy_start)
email_policy_links = email_auth_source[email_policy_start:email_policy_end]
assert 'AccountPolicyLink.configured.filter { $0.id == .privacy || $0.id == .terms }' in email_policy_links and \
       'if !links.isEmpty {' in email_policy_links and \
       'Link(link.title, destination: link.url)' in email_policy_links and \
       '.accessibilityIdentifier("auth.policy.\\(link.id.rawValue)")' in email_policy_links, \
    'Native sign-in and signup must reuse shared privacy/terms URLs and hide the section when no origin is configured.'
assert 'policyLinks' in email_auth_source[email_auth_source.index('struct EmailAuthPreviewView:'):], \
    'The shared policy links must remain mounted in the native email-auth shell.'
account_policy_links = source[source.index('private var additionalPolicyLinks: [AccountPolicyLink]?'):
                              source.index('private func accountPanel<Content: View>')]
assert 'AccountPolicyLink.configured.filter { $0.id != .accountDeletion }' in account_policy_links and \
       'AccountPolicyLink.configured.first(where: { $0.id == .accountDeletion })?.url' in source, \
    'Account & data must share the same configured policy URLs.'

for rpc in (
    'get_my_account_deletion_status',
    'request_my_account_deletion',
    'confirm_my_account_deletion',
    'confirm_my_account_deletion_with_policy',
    'cancel_my_account_deletion',
    'export_my_account_data',
):
    assert f'.rpc("{rpc}"' in source, f"Missing direct account lifecycle RPC: {rpc}"
backend_policy = source[source.index('private enum AccountLifecycleBackendPolicy'):source.index('private enum AccountLifecycleStatusLoadPolicy')]
assert 'static func access(' in backend_policy
assert 'previewEnabled == "YES"' in backend_policy
assert 'releaseEnabled == "YES"' in backend_policy
assert 'environment == "production"' in backend_policy
assert 'SupabaseBackendHostPolicy.isProductionHost(host)' in backend_policy
assert 'SupabaseBackendHostPolicy.isStagingHost(host)' in backend_policy
assert 'components.port == 54321' in backend_policy
assert 'releaseFlag = "COSIGN_ENABLE_ACCOUNT_LIFECYCLE"' in backend_policy
assert 'previewFlag = "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW"' in backend_policy
staging_launcher = (repo_root / "ios/scripts/build-staging-qa.sh").read_text()
staging_ui_runner = (repo_root / "ios/scripts/test-staging-auth-ui.sh").read_text()
info_plist = (repo_root / "ios/Cosign/Info.plist").read_text()
preview_config = (repo_root / "ios/Cosign/Config/Preview.xcconfig").read_text()
release_config = (repo_root / "ios/Cosign/Config/Release.xcconfig").read_text()
assert 'COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW = YES' in staging_launcher
assert 'COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES' in staging_launcher
assert 'info.get("COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW") != "YES"' in staging_launcher
assert '<key>COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW</key>' in info_plist
assert 'COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW = NO' in preview_config
assert 'COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW = NO' in release_config
assert 'COSIGN_BACKEND_ENVIRONMENT = production' in release_config
assert 'COSIGN_ENABLE_ACCOUNT_LIFECYCLE = NO' in release_config
first_staging_ui_build = staging_ui_runner.split('xcodebuild test \\\n', 1)[1].split('SIGNED_OUT_STATUS=$?', 1)[0]
assert 'COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES' in first_staging_ui_build
assert 'requestDeletion(requestID: UUID())' not in source
assert 'exportAccountData(requestID: UUID())' not in source

assert 'if passwordRecoveryStatusIsCurrent, let passwordRecoveryMessage' in source
assert 'accountLookupFinished, !accountLookupFailed' in source
assert 'passwordRecoveryStatusUserID' in source and 'passwordRecoveryStatusEmail' in source
assert 'clearPasswordRecoveryStatus()' in source

load_start = source.index('@MainActor\n    private func loadCurrentAccount(')
load_end = source.index('@MainActor\n    private func sendPasswordResetLink()', load_start)
load_flow = source[load_start:load_end]
cancellation = load_flow.index('if Task.isCancelled && !accountLookupFinished')
cancel_failed = load_flow.index('accountLookupFailed = true', cancellation)
cancel_finished = load_flow.index('accountLookupFinished = true', cancellation)
assert cancellation < cancel_failed < cancel_finished, \
    "A cancelled lookup must leave the Loading state and expose Retry."

start = source.index('@MainActor\n    private func sendPasswordResetLink()')
end = source.index('@MainActor private func setPasswordRecoveryStatus(', start)
reset_flow = source[start:end]
request = reset_flow.index('try await EmailAuthService.requestPasswordRecovery(')
after_request_check = reset_flow.index('guard let activeSession = client.auth.currentSession', request)
success_status = reset_flow.index('"If available, the reset email is on its way."', after_request_check)
assert request < after_request_check < success_status, \
    "Only report reset success after confirming the same account remains active."
assert 'Button(action: onSignOutRequested)' in source
assert '@Environment(\\.scenePhase) private var scenePhase' in source
assert '.onChange(of: scenePhase)' in source
assert 'guard phase == .active, !accountLookupLoading,\n                  !lifecycleActionInProgress else { return }' in source
assert 'if !lifecycleLoading { await loadCurrentAccount() }\n                await loadLifecycleStatus()' in source, \
    'Foreground must start a newer status read even when an older status read is pending.'
assert '.refreshable {\n                guard !lifecycleActionInProgress else { return }' in source
assert 'Task { await loadCurrentAccount() }' in source

status_start = source.index('@MainActor\n    private func loadLifecycleStatus(afterAction ')
status_end = source.index('@MainActor\n    private func requestAccountDeletion()', status_start)
status_flow = source[status_start:status_end]
status_precheck = status_flow.index(
    'let accessToken = try await lifecycleAccessToken('
)
status_request = status_flow.index('let status = try await AccountLifecycleService.loadStatus(accessToken: accessToken)')
status_identity_check = status_flow.index(
    'try await verifyLifecycleAccount(expectedUserID: expectedUserID, expectedEmail: expectedEmail)',
    status_request
)
status_policy_check = status_flow.index('AccountLifecycleStatusLoadPolicy.mayApply(', status_identity_check)
confirmation_reset = status_flow.index('AccountLifecycleConfirmationPolicy.shouldClear(', status_policy_check)
status_apply = status_flow.index('lifecycleStatus = status', status_policy_check)
status_confirmation_policy_check = status_flow.index(
    'AccountLifecycleConfirmationPolicy.authorization(for: status) != deletionConfirmationMode'
)
assert status_precheck < status_request < status_identity_check < status_policy_check < confirmation_reset < status_apply, \
    'A stale account lifecycle status response must never overwrite the current account state.'
receipt_lookup = status_flow.index('AccountLifecycleService.loadCancellationReceipt(')
assert status_request < receipt_lookup < status_identity_check
assert 'status.request?.id != cancellationID' in status_flow[status_request:receipt_lookup]
assert 'requestID: cancellationID, accessToken: accessToken' in status_flow[receipt_lookup:status_identity_check]
receipt_feedback = status_flow[status_apply:]
assert 'cancellationReceipt.id == cancellationID' in receipt_feedback
assert 'parseLifecycleDate(cancellationReceipt.cancelled_at) != nil' in receipt_feedback
assert 'kind: .deletionCancellation, ifMatching: cancellationID' in receipt_feedback
assert '"Previous deletion request cancelled."' in receipt_feedback
assert 'lifecycleStatus = cancellationReceipt' not in receipt_feedback
assert 'deletionConfirmation = ""' in status_flow[confirmation_reset:status_apply], \
    'Refreshed status must clear confirmation text after the request changes or leaves requested state.'
assert 'status.preflight?.allowsConfirmation != true || AccountLifecycleConfirmationPolicy.shouldClear(' in status_flow, \
    'A held or missing refreshed preflight must clear the previously typed confirmation phrase.'
preflight_reset = status_confirmation_policy_check
preflight_phrase_clear = status_flow.index('deletionConfirmation = ""', preflight_reset)
assert preflight_reset < preflight_phrase_clear < status_apply, \
    'A newly held or missing preflight must clear the phrase before applying refreshed status.'
assert 'let expectedEmail = currentAccountEmail' in status_flow
assert 'lifecycleStatusGeneration += 1' in status_flow
assert 'if request == lifecycleStatusGeneration' in status_flow
assert 'guard !lifecycleActionInProgress || action == lifecycleActionGeneration else { return }' in status_flow
status_change = status_flow[status_policy_check:confirmation_reset]
assert 'lifecycleStatus?.request?.id != status.request?.id' in status_change
assert 'lifecycleStatus?.request?.status != status.request?.status' in status_change
assert 'lifecycleSuccessMessage = nil' in status_change
assert 'showingDeletionRequestConfirmation = false' in status_change
assert 'lifecycleActionGeneration += 1' in source[source.index('private func invalidateLifecycleStatusContext()'):source.index('private func clearExportFile()')]
assert 'activeUserID: currentAccountUserID' in source[source.index('private func isCurrentLifecycleAction('):source.index('private func lifecycleMessage(for error: Error)')]
assert 'invalidateLifecycleStatusContext()' in source
assert '.onDisappear {\n            if exportShare == nil {\n                invalidateExportContext(preservingRetry: true)\n            }\n            invalidateLifecycleStatusContext()\n            if exportRetryAvailable {' in source

confirm_start = source.index('@MainActor\n    private func confirmAccountDeletion()')
confirm_end = source.index('@MainActor\n    private func exportAccountData()', confirm_start)
confirm_flow = source[confirm_start:confirm_end]
confirm_initial_gate = confirm_flow.index('guard let reviewedMode = deletionConfirmationMode else {')
confirm_status_refresh = confirm_flow.index(
    'let latestStatus = try await AccountLifecycleService.loadStatus(accessToken: accessToken)'
)
confirm_request_match = confirm_flow.index(
    'latestStatus.request?.request_id == requestID', confirm_status_refresh
)
confirm_policy_recheck = confirm_flow.index(
    'AccountLifecycleConfirmationPolicy.authorization(for: latestStatus) == reviewedMode', confirm_request_match
)
confirm_submission = confirm_flow.index(
    'AccountLifecycleService.confirmDeletion(', confirm_policy_recheck
)
assert confirm_initial_gate < confirm_status_refresh < confirm_request_match < confirm_policy_recheck < confirm_submission, \
    'Deletion confirmation must refresh server status and recheck the exact request and current policy before submitting.'
assert 'Nothing was confirmed.' in confirm_flow[:confirm_submission], \
    'A stale or unapproved cancellation period must fail closed with clear user feedback.'
assert 'latestStatus.request?.request_id == requestID' in confirm_flow
assert 'mode: reviewedMode, accessToken: accessToken' in confirm_flow
assert confirm_flow.count('AccountLifecycleService.confirmDeletion(') == 1
assert confirm_flow.index('confirmationDispatched = true') < confirm_submission
assert confirm_flow.index('guard confirmationDispatched,') < confirm_flow.index('serviceError.shouldRecheckConfirmation')
assert confirm_flow.index('confirmationError = serviceError') < confirm_flow.index('await loadLifecycleStatus(afterAction: action)')
assert 'else if let confirmationError,' in confirm_flow and \
       'lifecycleStatus?.request?.matches(requestID: requestID, status: .requested)' in confirm_flow, \
    "An old confirmation error must not be shown for a request that was cancelled or replaced."
assert '#if DEBUG && targetEnvironment(simulator)' in source and \
       '-cosign.dropAccountDeletionConfirmationResponseForUITests' in source, \
    "The lost acknowledgement hook belongs only in Debug Simulator builds."

confirm_service_start = source.index('static func confirmDeletion(')
confirm_service_end = source.index('static func cancelDeletion(', confirm_service_start)
confirm_service = source[confirm_service_start:confirm_service_end]
assert 'confirmationPolicy: mode.approvedPolicy' in confirm_service
confirm_rpc_start = source.index('case .confirmDeletion:', source.index('private static func call<Response: Decodable>'))
confirm_rpc_end = source.index('case .cancelDeletion:', confirm_rpc_start)
confirm_rpc = source[confirm_rpc_start:confirm_rpc_end]
assert 'if let confirmationPolicy' in confirm_rpc
assert '.rpc("confirm_my_account_deletion_with_policy"' in confirm_rpc
assert 'p_expected_policy_version: confirmationPolicy.policy_version' in confirm_rpc
assert 'p_expected_cancellation_days: confirmationPolicy.cancellation_days' in confirm_rpc
assert '.rpc("confirm_my_account_deletion"' in confirm_rpc, \
    'Legacy review-only confirmation must keep using its existing RPC.'
assert 'func matchesConsent(on request: AccountLifecycleDeletionRequest)' in source
assert 'return request.cancellationPolicy == policy' in source
assert 'request.cancellation_deadline_at == nil' in source
assert 'reviewedMode.matchesConsent(on: request)' in confirm_flow, \
    'The acknowledged receipt must match the exact legacy or versioned consent that was confirmed.'

assert status_policy_check < status_confirmation_policy_check < status_apply, \
    'A refreshed status with changed cancellation consent must invalidate the prior phrase before applying.'
assert 'deletionConfirmation = ""' in status_flow[status_confirmation_policy_check:status_apply]
assert 'deletionConfirmationIsFocused = false' in status_flow[status_confirmation_policy_check:status_apply]

reauth_start = source.index('private func beginLifecycleReauthentication()')
reauth_end = source.index('private func completeLifecycleReauthentication(', reauth_start)
reauth_capture = source[reauth_start:reauth_end]
assert 'lifecycleReauthenticationExpectedMode = deletionConfirmationMode' in reauth_capture
reauth_flow = source[reauth_end:source.index('private func lifecycleAccessToken(', reauth_end)]
reauth_confirm_start = reauth_flow.index('case .confirmDeletion:')
reauth_confirm_end = reauth_flow.index('case .cancelDeletion:', reauth_confirm_start)
reauth_confirm = reauth_flow[reauth_confirm_start:reauth_confirm_end]
assert reauth_confirm.index('await loadLifecycleStatus()') < \
       reauth_confirm.index('AccountLifecycleReauthenticationRequestPolicy.matches(') < \
       reauth_confirm.index('deletionConfirmationMode == pendingMode') < \
       reauth_confirm.index('await confirmAccountDeletion()'), \
    'Reauthentication must reload and revalidate exact request and policy intent before resuming confirmation.'
assert 'expectedRequestID: expectedRequestID' in reauth_confirm
assert 'currentRequestID: lifecycleStatus?.request?.request_id' in reauth_confirm
assert 'lifecycleErrorMessage = "The cancellation policy changed while you signed in. Review the current terms before confirming."' in reauth_confirm

for view_action, rpc, expected_status, next_function in [
    ('requestAccountDeletion', 'requestDeletion', 'requested', 'confirmAccountDeletion'),
    ('confirmAccountDeletion', 'confirmDeletion', 'confirmedPendingReview', 'cancelAccountDeletion'),
    ('cancelAccountDeletion', 'cancelDeletion', 'cancelled', 'beginLifecycleReauthentication'),
]:
    action_start = source.index(f'private func {view_action}()')
    action_end = source.index(f'private func {next_function}()', action_start)
    action_flow = source[action_start:action_end]
    rpc_start = action_flow.index(f'AccountLifecycleService.{rpc}(')
    assert '!lifecycleLoading' in action_flow[:rpc_start]
    identity_check = action_flow.index(
        'try await verifyLifecycleAccount(expectedUserID: expectedUserID, expectedEmail: expectedEmail)',
        rpc_start
    )
    reload = action_flow.index('await loadLifecycleStatus(afterAction: action)', identity_check)
    if view_action == 'confirmAccountDeletion':
        current_match = action_flow.index(
            'request.matches(requestID: requestID, status: .confirmedPendingReview)', reload
        )
        assert 'reviewedMode.matchesConsent(on: request)' in action_flow[current_match:]
    else:
        current_match = action_flow.index(
            f'lifecycleStatus?.request?.matches(requestID: requestID, status: .{expected_status})',
            reload
        )
    feedback = action_flow.index('lifecycleSuccessMessage = "', current_match)
    assert rpc_start < identity_check < reload < current_match < feedback
    assert 'lifecycleStatus =' not in action_flow[rpc_start:feedback], \
        'Only the current-status reader may update the screen after a deletion action acknowledges.'

request_flow = source[source.index('private func requestAccountDeletion()'):
                      source.index('private func confirmAccountDeletion()')]
assert request_flow.count('AccountLifecycleService.requestDeletion(') == 1
assert request_flow.index('submittedRequestID = requestID') < request_flow.index('AccountLifecycleService.requestDeletion(')
assert request_flow.index('guard submittedRequestID != nil,') < request_flow.index('requestError = serviceError') < request_flow.index('await loadLifecycleStatus(afterAction: action)')
assert 'else if let requestError, deletionRequestCanBeStarted' in request_flow, \
    "A competing request found by the status read takes precedence over a stale start error."

cancel_flow = source[source.index('private func cancelAccountDeletion()'):
                     source.index('private func beginLifecycleReauthentication()')]
assert cancel_flow.count('AccountLifecycleService.cancelDeletion(') == 1
assert cancel_flow.index('AccountLifecycleRequestAttemptStore.saveCancellation(') < cancel_flow.index(
    'AccountLifecycleService.cancelDeletion('
)
assert cancel_flow.index('guard cancellationDispatched,') < cancel_flow.index('serviceError.shouldRecheckCancellation')
assert cancel_flow.index('cancellationError = serviceError') < cancel_flow.index('await loadLifecycleStatus(afterAction: action)')
assert 'lifecycleStatus?.request?.matches(requestID: requestID, status: .cancelled)' in cancel_flow
assert 'else if let cancellationError, lifecycleStatus?.request?.id == requestID' in cancel_flow, \
    "An error on an older cancellation must not appear on a replacement request."

brand_reconciliation_flow = ui_test_source[
    ui_test_source.index("func testStagingBrandReconcilesReversibleDeletionFromSecondSession()"):
    ui_test_source.index("func testStagingCreatorCanPrepareAccountExport()")
]
assert brand_reconciliation_flow.index('guard before.erasureIsLocked,') < brand_reconciliation_flow.index('session.request(requestID)')
assert brand_reconciliation_flow.index('XCUIDevice.shared.press(.home)') < brand_reconciliation_flow.index('session.request(requestID)') < brand_reconciliation_flow.index('app.activate()')
assert brand_reconciliation_flow.index('app.wait(for: .runningBackground, timeout: 5)') < brand_reconciliation_flow.index('session.request(requestID)')
assert 'confirmButton.tap()' not in brand_reconciliation_flow
assert 'status.request?.request_id == requestID, status.request?.status == "requested"' in brand_reconciliation_flow
assert 'finished.request?.status, "cancelled"' in brand_reconciliation_flow

account_change = source.index('if previousUserID != user.id ||')
clear_export = source.index('invalidateExportContext()', account_change)
reset_state = source.index('deletionConfirmation = ""', account_change)
assert account_change < clear_export < reset_state, \
    'A newly signed-in account must not inherit the previous account export file.'

staff_retry_id = staff_review_source.index('.accessibilityIdentifier("staffDeletionReview.retry")')
staff_retry_start = staff_review_source.rfind('Button {', 0, staff_retry_id)
staff_retry = staff_review_source[staff_retry_start:staff_retry_id]
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in staff_retry and \
       '.contentShape(Rectangle())' in staff_retry, \
    'Staff deletion-review retry must remain full-width with a reliable 44pt hit area.'

staff_monitor = staff_review_source[
    staff_review_source.index('private func monitorAccess()'):
    staff_review_source.index('private func clearAfterAccessLoss(')
]
staff_load = staff_review_source[
    staff_review_source.index('private func load('):
    staff_review_source.index('private func acknowledgeReview(')
]
staff_acknowledge = staff_review_source[
    staff_review_source.index('private func acknowledgeReview('):
    staff_review_source.index('private func monitorAccess()')
]
staff_reset = staff_review_source[
    staff_review_source.index('private func clearQueue('):
    staff_review_source.index('private func currentUserID()')
]
assert 'await monitorAccess()' in staff_review_source
assert 'canReview(expectedOwnerID: ownerID)' in staff_monitor and 'StaffAccountDeletionReviewService.list(' not in staff_monitor
assert staff_monitor.index('generation == accessGeneration, pageGeneration == requestGeneration') < \
    staff_monitor.index('clearAfterAccessLoss(.denied)')
assert 'nextPage = nil' in staff_load[:staff_load.index('before: nextPage')]
assert 'clearAfterAccessLoss(accessError)' in staff_load and 'clearAfterAccessLoss(accessError)' in staff_acknowledge
assert staff_acknowledge.index('generation == accessGeneration else { return }') < \
    staff_acknowledge.index('requests[index].reviewed_at =')
for state in ('requestGeneration += 1', 'accessGeneration += 1', 'requests = []', 'cursor = nil',
              'hasMore = false', 'actionMessage = nil', 'actionErrorMessage = nil', 'acknowledgingRequestIDs = []'):
    assert state in staff_reset, f"Access loss must invalidate cached queue state: {state}"

print("Account lifecycle and staff deletion-review accessibility, export cleanup, retry, privacy, and reset-state contracts passed")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -parse "$view_source"
"$swift_compiler" -parse "$staff_review_source"
"$swift_compiler" \
    -parse-as-library \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_source" \
    -o "$test_dir/account-lifecycle-identity-tests"
"$test_dir/account-lifecycle-identity-tests"
