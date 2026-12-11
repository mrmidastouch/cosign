#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-room.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/CampaignRoomView.swift"
service_source="$repo_root/ios/Cosign/Sources/CampaignRoomService.swift"
deal_conversation_source="$repo_root/ios/Cosign/Sources/DealConversationView.swift"
test_source="$test_dir/CampaignRoomIdentityTests.swift"
{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum CampaignRoomChannel: String, Codable {/,/^}/p' \
        "$service_source"
    sed -n '/^struct CampaignRoomAttempt: Codable, Equatable {/,/^}/p' \
        "$service_source"
    sed -n '/^struct DealMessageLink: Equatable {/,/^}/p' \
        "$deal_conversation_source"
    sed -n '/^enum DealMessageLinkPolicy {/,/^}/p' \
        "$deal_conversation_source"
    sed -n '/^private struct CampaignRoomIdentity: Equatable {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^private enum CampaignRoomRefreshPolicy {/,/^}/p' \
        "$view_source" | sed 's/^private //'
    sed -n '/^enum CampaignRoomOwnerPolicy {/,/^}/p' \
        "$service_source"
    sed -n '/^enum CampaignRoomRetryPolicy {/,/^}/p' \
        "$service_source"
    cat "$repo_root/ios/tests/campaign-room/CampaignRoomIdentityTests.swift"
    cat "$repo_root/ios/tests/campaign-room/CampaignRoomRetryPolicyTests.swift"
    cat "$repo_root/ios/tests/campaign-room/CampaignRoomRecoveryFixtureTests.swift"
    cat "$repo_root/ios/tests/campaign-room/CampaignRoomRefreshPolicyTests.swift"
    cat "$repo_root/ios/tests/campaign-room/CampaignRoomMessageLinkTests.swift"
} > "$test_source"

grep -Fq '.task(id: realtimeTaskKey)' "$view_source"
grep -Fq 'let roomChanged = loadedRoomIdentity != roomIdentity' "$view_source"
grep -Fq 'CampaignRoomRefreshPolicy.canKeepLoadedContent(' "$view_source"
grep -Fq 'confirmedCurrentUser = !identityChanged' "$view_source"
grep -Fq 'Showing the last loaded messages.' "$view_source"
grep -Fq 'loadedChannel == channel &&' "$view_source"
grep -Fq 'context = nil' "$view_source"
grep -Fq 'sendGeneration += 1' "$view_source"
grep -Fq 'case main = "Group chat"' "$view_source"
grep -Fq 'Label("Shared campaign room", systemImage: "person.2.fill")' "$view_source"
grep -Fq 'workspaceID == nil ? "Creator deal" : "Brand workspace"' "$view_source"
grep -Fq ': "Group chat is shared with campaign participants."' "$view_source"
grep -Fq 'Text("Earlier messages couldn’t load.")' "$view_source"
grep -Fq 'Text("Announcements are posted by the brand.")' "$view_source"
grep -Fq 'let canComposeHere = tab.channel == .main || canAnnounce' "$view_source"
grep -Fq 'pending != nil || recoveryBlocked' "$view_source"
grep -Fq 'DealDeliverablesView.isEnabled(for: .creator)' "$view_source"
grep -Fq 'DealDeliverablesView(dealID: dealID, role: .creator, standalone: true)' "$view_source"
grep -Fq 'CampaignRoomService.creatorContext(' "$view_source"
grep -Fq 'CampaignRoomService.brandContext(' "$view_source"
grep -Fq 'CampaignRoomAttemptStore.save(attempt, userID: userID)' "$view_source"
grep -Fq 'CampaignRoomService.send(' "$view_source"
grep -Fq 'attempt, expectedOwnerID: userID' "$view_source"
grep -Fq 'CampaignRoomRetryPolicy.mayFallbackToPinnedSend(' "$view_source"
grep -Fq 'authorizationWasRejected: authorizationWasRejected' "$view_source"
grep -Fq 'recoveryStateWasInvalid: recoveryStateWasInvalid' "$view_source"
grep -Fq 'await authenticatedOwnerMatches(userID)' "$view_source"
grep -Fq 'case ownerChanged' "$service_source"
grep -Fq 'currentOwnerID == expectedOwnerID' "$service_source"
test "$(grep -Fc 'ownerRequestContext(expectedOwnerID:' "$service_source")" -ge 4
grep -Fq 'let requestClient = try CosignBackend.client(accessToken: session.accessToken)' "$service_source"
grep -Fq 'try verifyOwner(context, expectedOwnerID: expectedOwnerID)' "$service_source"
grep -Fq 'expectedOwnerID: requestedUser' "$view_source"
grep -Fq 'await reloadForCurrentOwner()' "$view_source"
grep -Fq 'Text(DealMessageLinkPolicy.attributedText(in: message.body))' "$view_source"
grep -Fq 'Text(DealMessageLinkPolicy.attributedText(in: attempt.body))' "$view_source"
grep -Fq 'ScrollViewReader { scrollProxy in' "$view_source"
grep -Fq '.onChange(of: visibleLocalEcho?.messageID)' "$view_source"
grep -Fq 'scrollProxy.scrollTo(messageID, anchor: .bottom)' "$view_source"
sed -n '/private func localEchoBubble(_ attempt: CampaignRoomAttempt)/,/^    private func localEchoStatus/p' \
    "$view_source" | grep -Fq '.id(attempt.messageID)'
grep -Fq 'DealMessageLinkPolicy.attributedText(in: message.body)' "$deal_conversation_source"
grep -Fq 'DealMessageLinkPolicy.attributedText(in: attempt.body)' "$deal_conversation_source"

python3 - "$view_source" "$service_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()
retry_start = source.index('if retry {', source.index('@MainActor private func send(retry: Bool)'))
send_start = source.index('CampaignRoomService.send(', retry_start)
retry = source[retry_start:send_start]
assert retry.index('CampaignRoomService.sendReceipt(') < retry.index('CampaignRoomRetryPolicy.mayFallbackToPinnedSend(')
assert retry.index('isCurrentAttempt(attempt, userID: userID)') < retry.index('CampaignRoomRetryPolicy.mayFallbackToPinnedSend(')
assert retry.index('CampaignRoomRetryPolicy.mayFallbackToPinnedSend(') < send_start - retry_start
assert send_start < source.index('await confirmSend(attempt, userID: userID, request: sendRequest)', send_start)
assert 'attempt, expectedOwnerID: userID' in source[send_start:send_start + 180]

composer_start = source.index('private var composer: some View {')
composer_end = source.index('@ViewBuilder private func messageComposerControls', composer_start)
composer = source[composer_start:composer_end]
recovery_start = composer.index('if recoveryBlocked {')
recovery_end = composer.index('} else if let pending', recovery_start)
recovery_block = composer[recovery_start:recovery_end]
assert 'Button("Reload") { Task { await load() } }' in recovery_block and \
       '.frame(minWidth: 88, minHeight: 44)' in recovery_block and \
       '.contentShape(Rectangle())' in recovery_block and \
       '.accessibilityHint("Reloads the saved send status.")' in recovery_block, \
    'The saved-send recovery button must keep its reload callback and expose a labeled 44pt hit target.'

load_start = source.index('@MainActor private func load() async {')
load_end = source.index('@MainActor private func loadChannel(', load_start)
load = source[load_start:load_end]
assert 'CampaignRoomAttemptStore.load(' in load and \
       'pending = saved' in load and 'draft = saved.body' not in load and \
       'tab = saved.channel == .announcement ? .announcement : .main' in load and \
       'recoveryBlocked = false' in load and 'recoveryBlocked = true' in load, \
    'A restored saved send must keep its exact identity and channel without overwriting the editor draft.'
notice_check = load.index('try await verifyNotificationAccess(expectedOwnerID: actorID)')
assert notice_check < load.index('CampaignRoomService.brandContext(') < load.index('context = loaded')
assert notice_check < load.index('CampaignRoomService.creatorContext(') < load.index('context = loaded')
assert load.index('guard !Task.isCancelled, request == loadGeneration', notice_check) < load.index('let identityChanged')
assert load.index('guard try CosignBackend.client.auth.currentSession?.user.id == actorID', notice_check) < load.index('let identityChanged')
assert load.rindex('guard try CosignBackend.client.auth.currentSession?.user.id == actorID') < load.index('context = loaded')
assert 'if notificationEntry == nil && (!identityChanged || initialChannel == nil)' in load
assert 'if notificationEntry != nil {\n                    resetForIdentityChange()' in load
assert 'tab = CampaignRoomTab(channel: notificationEntry == nil ? nil : initialChannel)' in source
assert 'initialChannel: CampaignRoomChannel(rawValue: notice.channel)' in source
notice_guard = load[load.index('private func verifyNotificationAccess('):]
assert notice_guard.index('guard notificationEntry.ownerID == expectedOwnerID') < \
       notice_guard.index('InAppNotificationsService.campaignRoomMessageNoticeRecord(')
assert 'target: notificationEntry.notice, expectedOwnerID: expectedOwnerID' in notice_guard
assert ') != nil else { throw CampaignRoomError.unavailable }' in notice_guard
assert 'notificationEntry.allowsLegacyFallback && error.code == "PGRST202"' in notice_guard
refresh = source[source.index('private func refreshRoom()'):source.index('private func load()')]
assert 'let shouldReconnect = notificationEntry != nil && failed' in refresh
assert refresh.index('await load()') < refresh.index('context != nil, !failed')
assert refresh.index('context != nil, !failed') < refresh.index('realtimeConnectionGeneration += 1')
assert 'Task { await refreshRoom() }' in source and '.refreshable { await refreshRoom() }' in source
assert retry.index('guard let pending else { return }') < retry.index('attempt = pending'), \
    'Retry must use the pinned attempt instead of generating a new message ID or body.'
assert 'case .confirmed:' in retry and \
       'await confirmSend(attempt, userID: userID, request: sendRequest)' in retry, \
    'An exact existing message should confirm the saved send without calling send again.'
channel = source[load_end:source.index('@MainActor private func loadMore()', load_end)]
assert 'legacyMessages: page.messages' in channel
assert channel.index('CampaignRoomService.sendReceipt(') < channel.index('isCurrentAttempt(pending, userID: requestedUser)')
assert channel.index('case .confirmed:') < channel.index('restoreDraft(for: channel)')
receipt = service[service.index('static func sendReceipt('):service.index('private static func ownerRequestContext(')]
assert 'p_message_id: attempt.messageID' in receipt and 'p_channel: attempt.channel' in receipt
assert 'receipt.message_id == attempt.messageID' in receipt and 'receipt.body == attempt.body' in receipt
assert 'error.code == "PGRST202"' in receipt and 'if let legacyMessages' in receipt
clear = source[source.index('private func clearPendingAttempt('):source.index('private func makeDraftSession(')]
assert clear.index('ConversationDraftStore.load(') < clear.index('matchesSentDraft(storedDraft')
assert clear.index('savedAttempt != attempt') < clear.index('ConversationDraftStore.clear(')
assert clear.index('matchesSentDraft(storedDraft') < clear.index('ConversationDraftStore.clear(')
assert 'current.matches(attemptDraftSession)' in clear and 'matchesSentDraft(draft, body: attempt.body)' in clear
assert 'preserveFilteredDraft: filtered' in source
assert clear.index('ConversationDraftStore.save(attempt.body, userID: owner, scope: attemptDraftSession.scope)') < \
       clear.index('CampaignRoomAttemptStore.clear(userID: owner, campaignID: campaignID)'), \
    "A filtered room send must preserve text in its exact channel draft before clearing the attempt."
restore = source[source.index('private func restoreDraft('):source.index('private func scheduleDraftSave()')]
assert 'guard pending == nil else { return }' in restore and 'draft = pending.body' not in restore
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_source" \
    -o "$test_dir/campaign-room-identity-tests"
"$test_dir/campaign-room-identity-tests"

"$swift_compiler" -parse "$view_source"
