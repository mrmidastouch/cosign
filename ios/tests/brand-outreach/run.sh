#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-outreach.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/BrandOutreachComposerView.swift"
service_source="$repo_root/ios/Cosign/Sources/CampaignOutreachService.swift"
store_source="$repo_root/ios/Cosign/Sources/CampaignOutreachAttemptStore.swift"
summaries_source="$repo_root/ios/Cosign/Sources/BrandCampaignSummariesService.swift"
deep_link_source="$repo_root/ios/Cosign/Sources/BrandApplicantDeepLinkView.swift"
policy_source="$test_dir/CampaignOutreachComposerPolicy.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source" "$service_source" "$store_source"

python3 - "$view_source" "$service_source" "$store_source" "$policy_source" "$deep_link_source" "$summaries_source" <<'PY'
from pathlib import Path
import sys

view_path, service_path, store_path, policy_path, deep_link_path, summaries_path = map(Path, sys.argv[1:])
view = view_path.read_text()
service = service_path.read_text()
store = store_path.read_text()
deep_link = deep_link_path.read_text()
summaries = summaries_path.read_text()

def block(source, marker):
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
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

for required in (
    '.task(id: composerContextKey)',
    '.task { await watchAuthChanges() }',
    'client.auth.authStateChanges',
    'resetForActorChange(nextOwnerID)',
    'await load()',
    'message = ""',
    'pending = nil',
    'dealID = nil',
    'activeSendOperationID = nil',
    'CampaignOutreachComposerPolicy.messageIssue(message)',
    'CampaignOutreachComposerPolicy.acceptsLoad(',
    'CampaignOutreachComposerPolicy.acceptsSend(',
    'activeSendOperationID = operationID',
    'Text(sendActionTitle)',
    'Text(selectedCampaign?.visibility == .inviteOnly',
    '"Select a published campaign for this invitation."',
    'if pending != nil { return "Check saved invitation" }',
    'if selectedCampaign == nil { return "Choose a campaign" }',
    'if messageTooLong { return "Shorten the message" }',
    'if messageIssue != nil { return "Add a message to continue" }',
    '"Retry saved invitation"',
    'Task { await checkSavedInvitation() }',
    'Button("Retry saved invitation") { Task { await send(retry: true) } }',
    'if retrySavedInvitationAvailable, pending != nil',
    'didTrySend = true',
    'attempt.workspaceID == workspaceID',
    'attempt.creatorProfileID == creator.creator_profile_id',
    'CampaignOutreachService.invitationCampaigns(',
    'hasPublishedCampaign: selectedCampaign != nil',
    'guard !loading, !isWorking, !recoveryBlocked, !actorMismatch, let userID,\n              loadedWorkspaceID == workspaceID, loadedCreatorProfileID == creator.creator_profile_id,\n              let authorization = catalog?.authorization else { return }',
    'guard let selectedCampaign else',
):
    assert required in view, f"Missing outreach-composer behavior: {required}"

for required in (
    'attempt, rpc: "send_campaign_outreach_offer",',
    'p_expected_actor_id: expectedActorID',
    'p_workspace_id: attempt.workspaceID',
    'p_creator_profile_id: attempt.creatorProfileID',
    'p_request_id: attempt.requestID',
    'p_message_id: attempt.messageID',
    'expectedActorID: expectedActorID, activeActorID: session.user.id',
    'CosignBackend.client(accessToken: session.accessToken)',
    'CampaignOutreachComposerPolicy.mayDispatch(',
    'ownerBeforeDispatch',
    'ownerAfterRequest',
    'let confirmedID: UUID? = try await requestClient',
    'enum CampaignOutreachComposerPolicy',
    'static func shouldResetForActorChange(',
    'static func invitationCampaigns(workspaceID: UUID, ownerID: UUID) async throws -> CampaignOutreachCatalog',
    'rpc("list_brand_outreach_campaigns"',
    'p_workspace_id: workspaceID, p_before_at: cursor?.updatedAt',
    'try requireCurrentActor(ownerID, authClient: authClient)',
    'catch let error as PostgrestError where cursor == nil && error.code == "PGRST202"',
    'guard isStaging else { throw CampaignOutreachError.campaignAccessUnavailable }',
    'guard membership?.role == "owner" else { throw CampaignOutreachError.campaignAccessUnavailable }',
    'let summaries = try await publishedCampaigns(workspaceID: workspaceID, ownerID: ownerID)',
    'requiresStagingWorkspaceOwner: authorization == .stagingWorkspaceOwner',
    'try await requireStagingWorkspaceOwner(attempt.workspaceID, ownerID: expectedActorID',
    'enum CampaignOutreachPageRules',
    'ISO8601FormatStyle(includingFractionalSeconds: true)',
):
    assert required in service, f"Missing outreach server/idempotency contract: {required}"

for required in (
    'SecItemAdd(add as CFDictionary, nil)',
    'if addStatus == errSecDuplicateItem',
    'saved == attempt',
    'kSecAttrService as String: service',
    'userID: userID, workspaceID: workspaceID',
):
    assert required in store, f"Missing saved-attempt safety contract: {required}"

assert 'SecItemUpdate' not in store, "A retry must not overwrite a different saved request"
for required in (
    'saved.actorUserID == nil || saved.actorUserID == userID',
    'let attempt = saved.bindingActor(userID)',
    'guard attempt.actorUserID == userID, attempt.isValid else',
    'guard saved == attempt else',
):
    assert required in store, f"Missing legacy/exact saved-attempt protection: {required}"

check_start = view.index('@MainActor private func checkSavedInvitation() async {')
check_end = view.index('@MainActor private func send(retry: Bool) async {', check_start)
check = view[check_start:check_end]
for required in (
    'pending.actorUserID == userID',
    'pending.workspaceID == workspaceID',
    'pending.creatorProfileID == creator.creator_profile_id',
    'CampaignOutreachService.savedInvitationDealID(pending)',
    'sendIsCurrent(operationID, attempt: pending)',
    'self.pending == pending',
    'confirmInvitation(confirmedDealID, attempt: pending)',
    'allowSavedInvitationRetry(after:',
    'notice = "Couldn’t check the invitation. Try checking again."',
):
    assert required in check, f"Missing read-only recovery behavior: {required}"
assert 'send(retry:' not in check, "Checking a saved invitation must not issue a send retry"
assert 'ProductAnalyticsService.record' not in check, "Receipt lookup must not emit send analytics"
assert 'error.localizedDescription' not in check, "Untrusted lookup errors must stay behind generic copy"
allow_retry_start = view.index('@MainActor private func allowSavedInvitationRetry(after message: String)')
allow_retry_end = view.index('@MainActor private func send(retry: Bool) async {', allow_retry_start)
allow_retry = view[allow_retry_start:allow_retry_end]
assert 'retrySavedInvitationAvailable = catalog != nil' in allow_retry, \
    "A receipt miss or unavailable RPC must only enable mutation retry if catalog access is confirmed."

send_start = view.index('@MainActor private func send(retry: Bool) async {')
send_end = view.index('private func loadIsCurrent(', send_start)
send = view[send_start:send_end]
assert 'guard retrySavedInvitationAvailable, let pending else { return }' in send, \
    "The mutation retry must remain a separate explicit action enabled after a null/unavailable receipt."
assert 'CampaignOutreachAttemptStore.save(attempt, userID: userID)' in send, \
    "A new invitation must be saved before its first write request."
assert 'try CampaignOutreachAttemptStore.clear(attempt, userID: userID)' in send, \
    "Only a definitive write rejection may clear the exact saved attempt."

receipt_start = service.index('static func savedInvitationDealID(')
receipt_end = service.index('private static func request(', receipt_start)
receipt = service[receipt_start:receipt_end]
assert 'rpc: "get_my_brand_campaign_outreach_receipt"' in receipt
assert 'ProductAnalyticsService.record' not in receipt, "Read-only receipt must not emit send analytics"

send_service_start = service.index('static func send(')
send_service_end = service.index('static func savedInvitationDealID(', send_service_start)
send_service = service[send_service_start:send_service_end]
assert 'ProductAnalyticsService.record' in send_service, "Confirmed sends should retain the existing send analytics"

catalog_start = service.index('static func invitationCampaigns(workspaceID: UUID, ownerID: UUID)')
catalog_end = service.index('private static func requireCurrentActor(', catalog_start)
catalog = service[catalog_start:catalog_end]
assert 'cursor == nil && error.code == "PGRST202"' in catalog, \
    "Compatibility fallback must be limited to the exact missing-RPC error on page one."
assert 'cursor == nil && error.code != "PGRST202"' not in catalog
assert 'catch let error as PostgrestError where error.code == "42501"' in catalog, \
    "Permission denial must fail closed instead of entering the compatibility fallback."
fallback_start = catalog.index('catch let error as PostgrestError where cursor == nil && error.code == "PGRST202"')
fallback_end = catalog.index('catch let error as PostgrestError where error.code == "42501"', fallback_start)
fallback = catalog[fallback_start:fallback_end]
assert fallback.count('requireStagingWorkspaceOwner(') >= 2, \
    "Compatibility summary read needs owner checks before and after it."
assert 'authorization: .stagingWorkspaceOwner' in fallback
assert 'BrandCampaignSummariesService.list(' not in catalog, \
    "The invitation picker should use its separately decoded scoped page contract."
assert 'BrandCampaignSummariesService.list(' in service, \
    "The independent brief-fit/summary read must remain available."
page_rpc = catalog.index('.rpc("list_brand_outreach_campaigns"')
actor_before_page = catalog.rfind('try requireCurrentActor(ownerID, authClient: authClient)', 0, page_rpc)
actor_after_page = catalog.index('try requireCurrentActor(ownerID, authClient: authClient)', page_rpc)
assert actor_before_page >= 0 and page_rpc > actor_before_page and actor_after_page > page_rpc, \
    "Each scoped page request must be fenced by the initiating actor before and after the read."
assert 'p_before_at: cursor?.updatedAt' in catalog and 'p_before_id: cursor?.campaignID' in catalog, \
    "The picker must carry both timestamp and ID across page windows."
assert 'try Task.checkCancellation()' in catalog
assert 'CampaignOutreachPageRules.validate(page, after: cursor, seenCampaignIDs: &seenCampaignIDs)' in catalog
assert 'guard page.count == CampaignOutreachPageRules.limit, let last = page.last else { break }' in catalog
assert 'campaign.visibility == .public || privateCampaignAccess' in view
assert 'selectedCampaignID = availableCampaigns.first?.campaign_id' in view

access_change_start = view.index('@MainActor private func invitationAccessChanged(')
access_change_end = view.index('@MainActor private func discardRejectedInvitation(', access_change_start)
access_change = view[access_change_start:access_change_end]
assert 'catalog = nil' in access_change
assert 'if retry {' in access_change and 'discardRejectedInvitation(attempt, userID: userID, message: message)' in access_change, \
    "A downgraded retry must preserve its saved attempt; a definitively rejected first send may clear it."
load_start = view.index('@MainActor private func load() async {')
load_end = view.index('@MainActor private func watchAuthChanges() async {', load_start)
load = view[load_start:load_end]
assert 'catalog = loadedCatalog' in load
assert 'if pending != nil { notice = "You can still check your saved invitation.' in load, \
    "Catalog failure should preserve the saved receipt check while disabling send retry."
assert 'campaignAccessUnavailable = (error as? CampaignOutreachError) == .campaignAccessUnavailable' in load

page_source = "import Foundation\n\n"
page_source += 'enum CosignCampaignVisibility: String, Codable { case `public`; case inviteOnly = "invite_only" }\n'
page_source += 'extension UUID { static let zero = UUID(uuidString: "00000000-0000-0000-0000-000000000000")! }\n\n'
page_source += block(service, 'enum CampaignOutreachError: Error') + '\n\n'
page_source += block(service, 'struct CampaignOutreachCampaign: Decodable {') + '\n\n'
page_source += block(summaries, 'struct BrandCampaignCursor {') + '\n\n'
page_source += block(summaries, 'enum BrandCampaignSummaryPageRules {') + '\n\n'
page_source += block(service, 'enum CampaignOutreachPageRules {') + '\n\n'
page_source += block(service, 'enum CampaignOutreachComposerPolicy {') + '\n'
policy_path.write_text(page_source)

loading_state = deep_link[deep_link.index('if visibleResolution == .loading {'):]
loading_state = loading_state[:loading_state.index('} else {')]
assert 'requestReferences' not in loading_state, "Routine loading state should not expose internal references"
assert 'accessibilityLabel("Loading application details")' in loading_state

print("Outreach picker, composer, and idempotency contract checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" \
    "$repo_root/ios/tests/brand-outreach/CampaignOutreachComposerPolicyTests.swift" \
    -o "$test_dir/campaign-outreach-composer-policy-tests"
"$test_dir/campaign-outreach-composer-policy-tests"
