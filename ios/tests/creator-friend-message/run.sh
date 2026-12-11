#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-friend-message-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
service_source="$repo_root/ios/Cosign/Sources/CreatorFriendsService.swift"
view_source="$repo_root/ios/Cosign/Sources/CreatorFriendConversationView.swift"
report_source="$repo_root/ios/Cosign/Sources/MessageSafetyReport.swift"
deal_view_source="$repo_root/ios/Cosign/Sources/DealConversationView.swift"
deal_service_source="$repo_root/ios/Cosign/Sources/DealMessagesService.swift"
room_view_source="$repo_root/ios/Cosign/Sources/CampaignRoomView.swift"

printf '%s\n' 'import Foundation' > "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^enum CreatorFriendConversationRequestContext {/,/^}/p' "$view_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^enum CreatorFriendConversationRealtimePolicy {/,/^}/p' "$view_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^enum CreatorFriendConversationAuthChangePolicy {/,/^}/p' "$view_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^enum CreatorFriendConversationAccessibility {/,/^}/p' "$view_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^enum CreatorFriendConversationComposerPolicy {/,/^}/p' "$view_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^enum CreatorFriendConversationRetryPolicy {/,/^}/p' "$view_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^enum CreatorFriendMutationOwnerPolicy {/,/^}/p' "$service_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^enum CreatorFriendThreadResultPolicy {/,/^}/p' "$service_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^enum CreatorFriendConversationAccessPolicy {/,/^}/p' "$service_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^struct CreatorFriendMessage:/,/^}/p; /^struct CreatorFriendMessageCursor[ :]/,/^}/p; /^struct CreatorFriendMessagePage {/,/^}/p' "$service_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"
sed -n '/^enum ConversationHistoryRefresh {/,/^}/p' "$deal_service_source" \
  >> "$test_dir/CreatorFriendConversationPolicies.swift"

# Compile the exact Foundation-only attempt model used by the app without
# linking Supabase, opening Keychain, or fabricating hosted conversation data.
printf '%s\n' 'import Foundation' > "$test_dir/CreatorFriendMessageAttempt.swift"
sed -n '/^struct CreatorFriendMessageAttempt:/,/^struct CreatorFriendAnalyticsSharing:/ { /^struct CreatorFriendAnalyticsSharing:/d; p; }' \
  "$service_source" >> "$test_dir/CreatorFriendMessageAttempt.swift"

# Compile the production report values and RPC payload while leaving
# Keychain, Supabase and SwiftUI out of this Foundation-only executable.
printf '%s\n' 'import Foundation' > "$test_dir/ContentSafetyReportAttempt.swift"
sed -n '/^enum ContentSafetyReportKind:/,/^enum ContentSafetyReportStoreError/ { /^enum ContentSafetyReportStoreError/d; p; }' \
  "$report_source" >> "$test_dir/ContentSafetyReportAttempt.swift"
sed -n '/^struct ContentSafetyReportSubmitParameters:/,/^}/p' "$report_source" >> "$test_dir/ContentSafetyReportAttempt.swift"

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CreatorFriendConversationPolicies.swift" \
  "$test_dir/CreatorFriendMessageAttempt.swift" \
  "$test_dir/ContentSafetyReportAttempt.swift" \
  "$repo_root/ios/tests/creator-friend-message/FriendConversationHistoryTests.swift" \
  "$repo_root/ios/tests/creator-friend-message/MessageAttemptIdentityTests.swift" \
  -o "$test_dir/creator-friend-message-tests"
"$test_dir/creator-friend-message-tests"

access_migration="$repo_root/supabase/migrations/20261127002100_creator_friend_access_invalidation.sql"
python3 - "$view_source" "$service_source" "$access_migration" "$report_source" \
  "$deal_view_source" "$room_view_source" <<'PY'
from pathlib import Path
import re
import sys

source = Path(sys.argv[1]).read_text()
service_source = Path(sys.argv[2]).read_text()
access_migration = Path(sys.argv[3]).read_text()
report_source = Path(sys.argv[4]).read_text()
deal_source = Path(sys.argv[5]).read_text()
room_source = Path(sys.argv[6]).read_text()

def block_from(text: str, marker: str) -> str:
    start = text.index(marker)
    opening = text.index("{", start)
    depth = 0
    for index in range(opening, len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return text[start:index + 1]
    raise AssertionError(f"Unclosed Swift block: {marker}")

body = source[source.index('    var body: some View {'):source.index('    @MainActor private func resetConversationState()')]
assert 'if !loading && !failed' not in body and '\n                composer\n' in body, \
    "The Creator friend composer must remain visible during history load and retry states."
composer_start = source.index('    private var composer: some View {')
composer_end = source.index('    private var messageInput: some View {', composer_start)
composer = source[composer_start:composer_end]
assert 'Text(loading' in composer or 'if loading {' in composer, \
    "The composer must explain that history is loading or needs retry."
assert '.disabled(!canEditDraft)' in source, \
    "Draft editing must wait until the authenticated owner is known."
assert '.disabled(!canSendDraft ||' in source, \
    "Sending must wait until the authorized conversation thread is loaded."
policy_start = source.index('static func canSend(')
policy_end = source.index('\n    }', policy_start)
send_policy = source[policy_start:policy_end]
assert 'threadIsLoaded' in send_policy and '!isLoading' not in send_policy and '!failed' not in send_policy, \
    "An already authorized thread should remain sendable during history refresh/recovery."
save_start = source.index('@MainActor private func scheduleDraftSave()')
save_end = source.index('@MainActor private func flushDraft()', save_start)
draft_save = source[save_start:save_end]
assert 'ConversationDraftStore.save(' in draft_save and '!loading' not in draft_save and '!failed' not in draft_save, \
    "Owner-scoped friend drafts must survive message-history loading and failures."
assert 'accessibilityIdentifier("creator.friend-messages.load-older")' in source
assert 'isCurrentAccountRequest(requestID, ownerID: actorID)' in source
assert 'discardStaleAccountRequest(requestID)' in source
assert 'guard isForeground, !sending else { return }' in source, \
    'History refreshes must remain paused while private conversation state is hidden.'
retry_start = source.index('if retry {', source.index('@MainActor private func send(retry: Bool) async {'))
retry_end = source.index('\n            submittedAttempt = true', retry_start)
retry_recovery = source[retry_start:retry_end]
assert 'CreatorFriendConversationRetryPolicy.mayFallbackToPinnedSend(' in retry_recovery and \
    'authorizationWasRejected: authorizationWasRejected' in retry_recovery and \
    'recoveryStateWasInvalid: recoveryStateWasInvalid' in retry_recovery, \
    "A retry may fall back to the same server-idempotent attempt only after owner/thread checks and non-integrity history errors."
assert 'CreatorFriendsService.hasMessageReceipt(' in retry_recovery and \
    'if hasReceipt {' in retry_recovery and \
    'finishSavedSend(attempt, userID: userID,' in retry_recovery, \
    "An exact receipt outside the latest page must confirm the saved send before it can replay."
start = source.index('@MainActor private func refresh() async')
end = source.index('@MainActor private func loadMore() async', start)
refresh = source[start:end]
assert 'CreatorFriendsService.hasMessageReceipt(' in refresh and \
    'if hasReceipt, !sending, isCurrentConversation(attempt)' in refresh and \
    'messageIsOlder: !isOnPage' in refresh, \
    "Reopening must recover the original send without creating a synthetic timeline row."
start = source.index('@MainActor private func finishSavedSend(')
end = source.index('private func isCurrentConversation(', start)
finish = source[start:end]
assert 'attempt.hasSameBody(as: savedDraft.trimmingCharacters' in finish and \
    'CreatorFriendMessageAttemptStore.clear(attempt, userID: userID)' in finish, \
    "Receipt cleanup must preserve unrelated drafts and clear only the confirmed attempt."
assert 'CreatorFriendsService.send(\n                attempt, expectedOwnerID: userID' in source, \
    "A history-read fallback must resubmit the saved attempt, never create a new message ID or body."
send_rpc = source.index('let confirmedMessageID = try await CreatorFriendsService.send(')
send_catch = source.index('} catch let error as PostgrestError {', send_rpc)
send_completion = source[send_rpc:send_catch]
assert send_completion.index('guard requestID == historyRequestID else { return }') < send_completion.index('pendingSendConfirmed = true'), \
    "A late send response must not mutate state after its conversation request is stale."
assert send_completion.index('guard await isCurrentAccountRequest(requestID, ownerID: userID)') < send_completion.index('pendingSendConfirmed = true'), \
    "A send response must be checked against the active signed-in owner before updating delivery state."
assert send_completion.index('isCurrentConversation(attempt)') < send_completion.index('pendingSendConfirmed = true'), \
    "A send response must still belong to the visible thread and saved attempt."
send_service_start = service_source.index('static func send(')
send_service_end = service_source.index('\n    private static func validProfile', send_service_start)
send_service_method = service_source[send_service_start:send_service_end]
assert 'expectedOwnerID: UUID' in send_service_method, \
    "A private friend-message send must be tied to the owner who opened the conversation."
assert 'expectedOwnerID: expectedOwnerID' in send_service_method and 'try await mutate(' in send_service_method, \
    "Friend-message sends must use the session-pinned mutation path."
mutation_start = service_source.index('private static func mutate<')
mutation_end = service_source.index('private static func validTimestamp', mutation_start)
mutation = service_source[mutation_start:mutation_end]
assert 'ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)' in mutation and \
    'context.requestClient' in mutation and 'verifyOwner(context, expectedOwnerID: expectedOwnerID)' in mutation, \
    "Friend-message sends must use the initiating owner's pinned request context."
request_context_start = service_source.index('private static func ownerPinnedRequestContext(')
request_context_end = service_source.index('private static func verifyOwner(', request_context_start)
request_context = service_source[request_context_start:request_context_end]
assert 'CosignBackend.client(accessToken: session.accessToken)' in request_context and \
    'verifyOwner(context, expectedOwnerID: expectedOwnerID)' in request_context, \
    "A friend-message send must use the initiating owner's access token if auth changes."
thread_service_start = service_source.index('static func thread(\n        profileID: UUID')
thread_service_end = service_source.index('static func messages(', thread_service_start)
thread_service = service_source[thread_service_start:thread_service_end]
assert 'CreatorFriendThreadResultPolicy.accepts(' in thread_service and \
    'returnedProfileID: $0.profile_id' in thread_service and \
    'requestedProfileID: profileID' in thread_service, \
    "The opened friend conversation must validate the returned thread's Creator identity."
assert 'accessibilityLabel(CreatorFriendConversationAccessibility.sendLabel(' in source
assert '@FocusState private var composerFocused: Bool' in source
assert '.focused($composerFocused)' in source
assert 'Button("Done") { composerFocused = false }' in source
composer_start = source.index('private var messageInput: some View {')
composer_end = source.index('private var sendButton: some View {', composer_start)
message_input = source[composer_start:composer_end]
assert '.foregroundStyle(ink)' in message_input, \
    "Typed message text must use the conversation's explicit light/dark foreground."
assert '.tint(linkAccent)' in message_input, \
    "The message caret and selection must use the conversation accent on glass."
assert 'Text("No messages yet")' in source
assert re.search(r'if orderedMessages\.isEmpty\s*\{\s*emptyConversation', source), \
    "A pending local echo must suppress the empty state before server history confirms it."
assert 'if messages.isEmpty {\n                                emptyConversation' not in source
restore_start = source.index('if let saved = try CreatorFriendMessageAttemptStore.load(')
restore_end = source.index('if draftRestoredThreadID != resolved.thread_id', restore_start)
restore_attempt = source[restore_start:restore_end]
assert 'draft = pending.body' not in restore_attempt, \
    "A restored retry should appear once as a transcript bubble, not remain duplicated in the disabled composer."
send_start = source.index('@MainActor private func send(retry: Bool) async {')
send_attempt = source.index('pending = attempt', send_start)
send_attempt_end = source.index('\n        }\n        notice = nil', send_attempt)
new_send_attempt = source[send_attempt:send_attempt_end]
assert 'draft = ""' in new_send_attempt, \
    "After securing a new attempt, the text must move from the composer to its immediate local echo."
assert 'ScrollViewReader { scrollProxy in' in source, \
    "The transcript needs an addressable scroll target for local send echoes."
assert 'messageWithActions(row)\n                                        .id(row.message.message_id)' in source, \
    "Each transcript bubble must expose its stable message ID as a scroll target."
assert '.onChange(of: pending?.messageID)' in source and \
    'scrollToPendingMessage(using: scrollProxy)' in source and \
    'proxy.scrollTo(messageID, anchor: .bottom)' in source, \
    "Creating a pending send must reveal the outgoing bubble even in a long thread."
assert '.onChange(of: thread?.thread_id)' in source, \
    "A restored retry must scroll into view after its authenticated thread loads."
assert 'private func friendProfileLink(_ thread: CreatorFriendThread)' in source
assert 'CreatorFriendProfileView(profileID: thread.profile_id)' in source
assert 'accessibilityIdentifier("creator.friend-messages.profile-link")' in source
assert 'accessibilityLabel("View \\(thread.display_name)’s profile")' in source
friend_identity_start = source.index('private func friendIdentity(_ thread: CreatorFriendThread)')
friend_identity_end = source.index('private var privacyMark:', friend_identity_start)
friend_identity = source[friend_identity_start:friend_identity_end]
assert 'ViewThatFits(in: .horizontal)' in friend_identity and \
       friend_identity.count('Text("@\\(thread.handle)")') == 2 and \
       '.lineLimit(1)' in friend_identity and \
       '.fixedSize(horizontal: true, vertical: false)' in friend_identity and \
       '.fixedSize(horizontal: false, vertical: true)' in friend_identity and \
       '.truncationMode(.middle)' not in friend_identity, \
    'The conversation header handle must stay on one line when it fits and wrap fully when it does not.'
message_bubble_start = source.index('private func messageBubble(_ row: CreatorFriendConversationRow)')
message_bubble_end = source.index('private func scrollToPendingMessage(', message_bubble_start)
message_bubble = source[message_bubble_start:message_bubble_end]
assert 'if dynamicTypeSize.isAccessibilitySize {' in message_bubble and \
       'VStack(alignment: message.sent_by_me ? .trailing : .leading, spacing: 2)' in message_bubble and \
       'Text(deliveryState.title)' in message_bubble and \
       'Text(timeLabel(message.sent_at))' in message_bubble and \
       'HStack(spacing: 4)' in message_bubble, \
    'Delivery status and timestamp must stack at accessibility sizes while retaining their compact horizontal row.'
assert 'private func deliveryStateIndicator(_ state: CreatorFriendMessageDeliveryState)' in message_bubble and \
       '.fixedSize(horizontal: false, vertical: true)' in message_bubble, \
    'Long delivery status copy must wrap vertically and preserve the state indicator.'
assert 'private var conversationSignature' not in source
assert source.count('.frame(maxWidth: CosignTheme.workspaceContentMaxWidth)') == 3, \
    "Conversation content, header, and composer must share the workspace width token."
assert source.count('.padding(.horizontal, CosignTheme.mobileContentInset)') == 3, \
    "Conversation content, header, and composer must share the mobile edge inset."
assert '.task { await watchAuthChanges() }' in source
assert 'for await (event, session) in client.auth.authStateChanges' in source
block_action = block_from(source, '@MainActor private func blockCreator() async {')
assert 'let expectedOwnerID = userID' in block_action
assert 'actorID == expectedOwnerID' in block_action
assert 'userID = actorID' not in block_action, \
    'Blocking a Creator must stay bound to the account that opened the conversation.'
assert block_action.index('actorID == expectedOwnerID') < block_action.index('CreatorFriendActionAttemptStore.save(')
assert block_action.index('try await attempt.perform(expectedOwnerID: expectedOwnerID)') < \
    block_action.index('dismiss()')
assert 'safetyActionRequestID = actionID' in block_action and \
    block_action.count('isCurrentSafetyAction(actionID, ownerID: expectedOwnerID)') >= 3, \
    'Block outcomes must use their action-owned generation, independent of message-history invalidation.'
assert 'historyRequestID' not in block_action, \
    'An access-change history fence must not abort the local block receipt or exact cleanup.'
assert 'func isCurrentSafetyAction(_ actionID: UUID, ownerID: UUID) -> Bool' in source and \
       'safetyActionRequestID == actionID' in source, \
    'The block receipt has an independent action generation, so history invalidation cannot stale it.'
refresh_start = source.index('@MainActor private func refresh() async {')
refresh_end = source.index('@MainActor private func loadMore() async {', refresh_start)
refresh = source[refresh_start:refresh_end]
assert 'if let pendingSafetyAction,' in refresh and \
       'CreatorFriendActionAttemptStore.clear(pendingSafetyAction, userID: actorID)' in refresh and \
       'await isCurrentAccountRequest(requestID, ownerID: actorID)' in refresh, \
    'A restored block receipt must be cleared only after an owner-pinned read confirms it.'
report_start = source.index('private struct CreatorFriendConversationReportSheet: View {')
report_sheet = source[report_start:]
assert 'let expectedOwnerID: UUID?' in report_sheet
assert 'guard let expectedOwnerID, actorID == expectedOwnerID else {' in report_sheet
assert 'guard let ownerID = expectedOwnerID, userID == expectedOwnerID else {' in report_sheet
assert 'guard actorID == ownerID else {' in report_sheet
assert 'attempt.perform(expectedOwnerID: ownerID)' in report_sheet
assert 'CreatorFriendConversationReportSheet(profileID: profileID, expectedOwnerID: userID)' in source, \
    'A chat report must be tied to the account that opened the conversation.'
scene_change_start = source.index('.onChange(of: scenePhase) { _, phase in')
scene_change_end = source.index('.onChange(of: draft)', scene_change_start)
scene_change = source[scene_change_start:scene_change_end]
assert 'if phase == .active {\n                Task { await refresh() }' in scene_change and \
    '} else {\n                hidePrivateConversationWhileInactive()' in scene_change, \
    'Returning to the chat must reload the full thread after private state is hidden in background.'
background_start = source.index('@MainActor private func hidePrivateConversationWhileInactive()')
background_end = source.index('@MainActor private func watchAuthChanges() async {', background_start)
background_clear = source[background_start:background_end]
assert background_clear.index('flushDraft()') < background_clear.index('historyRequestID = UUID()') < \
    background_clear.index('messages = []'), \
    'The chat must preserve its device-side draft/retry before clearing/fencing private content.'
for text in (
    'thread = nil', 'messages = []', 'cursor = nil', 'draft = ""',
    'pending = nil', 'composerFocused = false', 'historyRequestID = UUID()',
):
    assert text in background_clear, f'Background privacy must clear or fence {text}.'
schedule_draft = source[source.index('@MainActor private func scheduleDraftSave()'):source.index('@MainActor private func flushDraft()')]
assert 'guard isForeground,' in schedule_draft and 'guard !Task.isCancelled, isForeground,' in schedule_draft, \
    'A delayed draft save must not recreate visible private composer text after background clearing.'
flush_draft = source[source.index('@MainActor private func flushDraft()'):source.index('private func isVisibleConversation(')]
assert 'if pending == nil {' in flush_draft and 'ConversationDraftStore.save(' in flush_draft and \
    'if pending == nil, !sending' not in flush_draft, \
    'The unsubmitted draft must survive if the app backgrounds before an idempotent retry is secured.'
refresh_start = source.index('@MainActor private func refresh() async {')
assert 'guard isForeground, !sending else { return }' in source[refresh_start:], \
    'Auth changes while backgrounded must not fetch private conversation state.'
assert 'historyRequestID = UUID()' in source[source.index('private func clearConversationForAccountSwitch()'):], \
    "An owner change must fence in-flight private conversation requests."
for method, following in [
    ('private func refresh() async', 'private func loadMore() async'),
    ('private func loadMore() async', 'private func send(retry: Bool) async'),
    ('private func send(retry: Bool) async', 'private func hasMatchingMessage('),
    ('private func refreshAfterSend(', 'private func finishSavedSend('),
    ('private func refreshLatest() async', 'private func scheduleQueuedLatestRefresh()'),
]:
    section = source[source.index(method):source.index(following, source.index(method))]
    assert 'concealConversationIfAccessWasRevoked(error)' in section, \
        f"{method} must hide cached messages when the server revokes friendship access."
assert 'if concealConversationIfAccessWasRevoked(error) { return }\n                    hasReceipt = false' in refresh, \
    "Receipt access denial must also hide loaded private messages."
assert 'conversationAccessUnavailable = true' in source and 'messages = []' in source[
    source.index('private func concealConversationIfAccessWasRevoked('):
    source.index('private func conversationHeader(')
], "Explicit friendship revocation must clear rendered private history."
assert '!conversationAccessUnavailable' in source[source.index('private var canEditDraft: Bool'):source.index('private var canSendDraft: Bool')], \
    "The composer must not remain editable against a revoked conversation."

revalidate_start = source.index('@MainActor private func revalidateConversationAccess(ownerID: UUID) async {')
revalidate_end = source.index('@MainActor private func watchForMessageInvalidations()', revalidate_start)
revalidate = source[revalidate_start:revalidate_end]
assert 'CreatorFriendsService.thread(\n                profileID: profileID, expectedOwnerID: ownerID' in revalidate, \
    'Access changes must recheck the exact Creator profile through the owner-scoped thread RPC.'
assert 'let requestID = historyRequestID' in revalidate, \
    'Access rechecks must capture the active account/history generation before awaiting.'
assert 'current.thread_id == thread.thread_id' in revalidate and \
       'current.connection_version == thread.connection_version' in revalidate, \
    'A recheck may retain content only for the exact open thread and friendship version.'
assert 'concealConversationIfAccessWasRevoked(error)' in revalidate and \
       'if concealConversationIfAccessWasRevoked(error)' not in revalidate, \
    'Non-authorization failures must not be mistaken for confirmed friendship access loss.'
for busy_guard in ('!sending', '!loadingMore', '!loading', '!refreshingMessages'):
    assert busy_guard not in revalidate, \
        f'Access rechecks must not wait for the busy conversation operation ({busy_guard}).'
assert 'await isCurrentAccountRequest(requestID, ownerID: ownerID)' in revalidate, \
    'Late access results must be ignored after an owner or history-generation change.'

realtime_start = source.index('@MainActor private func watchForMessageInvalidations() async {')
realtime_end = source.index('@MainActor private func blockCreator() async {', realtime_start)
realtime = source[realtime_start:realtime_end]
assert 'client.channel(\n                    InAppNotificationRealtimeContract.topic(for: ownerID)' in realtime and \
       'config.isPrivate = true' in realtime, \
    'The event stream must stay on the authenticated owner’s private notification topic.'
assert 'channel.broadcastStream(event: "creator_friend_access_changed")' in realtime and \
       'for await _ in accessChanges' in realtime and \
       'await revalidateConversationAccess(ownerID: ownerID)' in realtime, \
    'The dedicated access event must revalidate even when message history or sending is busy.'
assert 'channel.broadcastStream(\n                    event: InAppNotificationRealtimeContract.event' in realtime and \
       'for await _ in updates' in realtime and 'await refreshLatest()' in realtime, \
    'The normal message-history invalidation stream must remain active alongside access events.'
assert 'accessTask.cancel()' in realtime and 'reconnectTask.cancel()' in realtime and \
       'await client.removeChannel(channel)' in realtime, \
    'Both event consumers and their private channel must be canceled on exit/reconnect.'

send = block_from(source, '@MainActor private func send(retry: Bool) async {')
send_defer = send[send.index('defer {'):send.index('let threadID = thread.thread_id')]
assert 'if requestID == historyRequestID' in send_defer and 'sending = false' in send_defer, \
    'A late send completion must not reset state belonging to a newer history generation.'
latest_refresh = block_from(source, '@MainActor private func refreshLatest() async {')
latest_defer = latest_refresh[latest_refresh.index('defer {'):latest_refresh.index('do {')]
assert 'if requestID == historyRequestID' in latest_defer and 'refreshingMessages = false' in latest_defer, \
    'A late latest-page completion must not reset a newer refresh.'

bridge = block_from(service_source, '@MainActor static func latestPages(')
assert 'ownerPinnedRequestContext(expectedOwnerID: expectedOwnerID)' in bridge
assert 'messagePage(threadID: threadID, context: context, before: before, limit: 30)' in bridge
page_read = block_from(service_source, 'private static func messagePage(')
rpc = page_read.index('.rpc("list_creator_friend_messages"')
session_guard = 'try verifyMessageSession(context)'
session_verifier = block_from(service_source, 'private static func verifyMessageSession(')
assert 'context.authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity)' in session_verifier
assert 'guard current == context.sessionIdentity' in session_verifier
assert page_read.index(session_guard) < rpc < page_read.rindex(session_guard), \
    'Every bridge page must use the same pinned Auth session before and after its thread-scoped RPC.'
assert 'p_thread_id: threadID, p_before_at: before?.sentAt' in page_read and 'p_before_id: before?.messageID' in page_read

manual = block_from(source, '@MainActor private func refresh() async {')
after_send = block_from(source, '@MainActor private func refreshAfterSend(')
for name, method, scope, owner, publish in (
    ('manual', manual, 'threadID: resolved.thread_id, expectedOwnerID: actorID', 'actorID', 'applyHistory(page.merging(with: loaded))'),
    ('Realtime', latest_refresh, 'threadID: threadID, expectedOwnerID: ownerID', 'ownerID', 'applyHistory(page.merging(with: loaded))'),
    ('post-send', after_send, 'threadID: attempt.threadID, expectedOwnerID: userID', 'userID', 'applyHistory(page.merging(with: loaded))'),
    ('send retry', send, 'threadID: thread.thread_id, expectedOwnerID: userID', 'userID', 'applyHistory(history)'),
):
    fetch = method.index('try await CreatorFriendsService.latestPages(')
    publish_index = method.index(publish, fetch)
    transaction = method[fetch:publish_index]
    assert scope in transaction and r'overlapping: Set(loaded.messages.map(\.id))' in transaction, \
        f'{name} must build its bridge against the captured history of the exact owner and thread.'
    assert f'isCurrentAccountRequest(requestID, ownerID: {owner})' in transaction, \
        f'{name} must reject a stale owner or generation before publishing history.'
    assert 'messages =' not in transaction and 'cursor =' not in transaction
assert 'thread?.thread_id == resolved.thread_id' in manual and 'thread?.connection_id == resolved.connection_id' in manual
assert 'thread?.connection_version == resolved.connection_version' in manual
assert 'sameConversation ? loadedHistory : CreatorFriendMessagePage(messages: [], nextCursor: nil)' in manual
assert 'self.thread?.thread_id == threadID' in latest_refresh
assert 'guard isCurrentConversation(attempt) else' in after_send and 'guard isCurrentConversation(attempt) else' in send
publisher = block_from(source, 'private func applyHistory(')
assert 'messages = page.messages' in publisher and 'cursor = page.nextCursor' in publisher
takeover = block_from(send, 'if refreshingMessages || loadingMore {')
assert 'historyRequestID = UUID()' in takeover and 'queuedLatestRefresh = true' in takeover
assert send.index('guard canSendDraft else') < send.index(takeover) < send.index('let requestID = historyRequestID')

conceal_start = source.index('@MainActor private func concealConversation()')
conceal_end = source.index('private func conversationHeader(', conceal_start)
conceal = source[conceal_start:conceal_end]
for cleared in ('thread = nil', 'messages = []', 'cursor = nil', 'conversationAccessUnavailable = true'):
    assert cleared in conceal, f'Confirmed access loss must clear private history state: {cleared}'
for preserved in ('draft =', 'pending =', 'pendingSafetyAction =', 'safetyActionRequestID ='):
    assert preserved not in conceal, f'History invalidation must preserve independent local action state: {preserved}'

assert "'creator_friend_access_changed'" in access_migration and \
       "'notifications_changed'" not in access_migration, \
    'The friendship trigger must use its dedicated event instead of duplicating normal feed invalidations.'
assert "old.state = 'accepted' and new.state = 'removed'" in access_migration and \
       'array[new.user_low_id, new.user_high_id]' in access_migration, \
    'An accepted friendship removal must notify both participants, including block and unfriend.'
assert "using '{}'::jsonb, 'creator_friend_access_changed', v_topic, true" in access_migration, \
    'The private realtime payload must be empty and contain no conversation or actor data.'
assert "'user:' || v_recipient::text || ':notifications'" in access_migration and \
       'for each row' in access_migration, \
    'The event must use each participant’s existing private notification topic.'

message_with_actions = block_from(source, 'private func messageWithActions(_ row: CreatorFriendConversationRow)')
assert 'available: !row.message.sent_by_me && isForeground && !conversationAccessUnavailable' in message_with_actions and \
       'open: { openMessageReport(row.message) }' in message_with_actions, \
    'Only an inbound message in an active, available conversation can expose the report action.'
open_message_report = block_from(source, 'private func openMessageReport(_ message: CreatorFriendMessage)')
for text in (
    '!message.sent_by_me', 'isForeground', '!conversationAccessUnavailable',
    'let thread', 'let userID', '(try? CreatorFriendsService.currentOwnerID()) == userID',
    'messages.contains(where: { $0.message_id == message.message_id && !$0.sent_by_me })',
    'kind: .friendMessage, ownerID: userID, contextID: thread.thread_id, messageID: message.message_id',
):
    assert text in open_message_report, f'Message report target must be pinned to exact inbound context: {text}'

report_target = block_from(report_source, 'struct ContentSafetyReportTarget: Codable')
for text in ('let kind: ContentSafetyReportKind', 'let ownerID: UUID', 'let contentID: UUID',
             'let contextID: UUID?', 'let version: Int?', 'var id: UUID { contentID }'):
    assert text in report_target, f'Report target must identify exact content, account, and applicable context/version: {text}'
assert 'if values.contains(.kind)' in report_target and \
       'kind = .friendMessage' in report_target and 'forKey: .threadID' in report_target and \
       'if kind == .friendMessage' in report_target and 'forKey: .contextID' in report_target, \
    'Shared target coding must preserve old Friend target data while separating new target kinds.'
report_attempt = block_from(report_source, 'struct ContentSafetyReportAttempt: Codable')
assert 'let target: ContentSafetyReportTarget' in report_attempt and \
       'let requestID: UUID' in report_attempt and \
       'let reason: ContentSafetyReportReason' in report_attempt and \
       'let details: String' in report_attempt
assert 'details == details.trimmingCharacters(in: .whitespacesAndNewlines)' in report_attempt and \
       '(1...1_200).contains(details.unicodeScalars.count)' in report_attempt, \
    'A report must contain 1–1,200 trimmed Unicode scalars.'
assert 'target.isValid' in report_attempt, 'A malformed saved public target must fail before send or recovery.'

report_store = block_from(report_source, 'enum ContentSafetyReportStore {')
for text in (
    'backend.absoluteString', 'target.ownerID.uuidString', 'accountParts += [contextID.uuidString, target.contentID.uuidString]',
    'kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly',
    'JSONEncoder().encode(attempt)', 'attempt.target == target', 'saved == attempt',
    'com.cosign.creator-friend-message-report', 'com.cosign.message-safety-report',
    'com.cosign.public-content-safety-report', 'accountParts += [target.kind.rawValue, target.contentID.uuidString]',
    'if let version = target.version { accountParts.append(String(version)) }',
    'if !isFriendMessage { accountParts.append(target.kind.rawValue) }',
):
    assert text in report_store, f'The local report intent must be device-only and target-kind isolated: {text}'

report_service = block_from(report_source, 'static func reportContent(_ attempt: ContentSafetyReportAttempt)')
for text in (
    'guard attempt.isValid', '"submit_content_safety_report"',
    'params: ContentSafetyReportSubmitParameters(attempt: attempt)', 'expectedOwnerID: attempt.target.ownerID',
):
    assert text in report_service, f'The shared report RPC must preserve the exact saved intent: {text}'
report_receipt_service = block_from(report_source, 'static func reportReceipt(_ attempt: ContentSafetyReportAttempt)')
assert 'get_my_content_report_receipt' in report_receipt_service and \
       'p_request_id: attempt.requestID' in report_receipt_service and \
       'expectedOwnerID: attempt.target.ownerID' in report_receipt_service and \
       'submit_content_safety_report' not in report_receipt_service, \
    'Receipt recovery must be read-only and validated against the original owner.'
report_request = block_from(report_source, 'private static func request<Parameters: Encodable, Result: Decodable>(')
assert report_request.index('session.user.id == expectedOwnerID, currentOwnerID == expectedOwnerID') < \
       report_request.index('CosignBackend.client(accessToken: session.accessToken)') < \
       report_request.index('try Task.checkCancellation()') < \
       report_request.index('requestClient.rpc(function, params: params)') < \
       report_request.index('guard currentOwnerID == expectedOwnerID'), \
    'The current account must match before and after the report RPC.'

message_action = block_from(report_source, 'struct MessageSafetyReportAction: ViewModifier')
assert '.contextMenu' in message_action and 'Button("Report message"' in message_action
assert '.accessibilityAction(named: Text("Report message"), open)' in message_action
public_content = block_from(report_source, 'enum PublicSafetyReportContent: Equatable')
assert 'ContentSafetyReportTarget(ownerID: ownerID, profileID: id)' in public_content
assert 'ContentSafetyReportTarget(ownerID: ownerID, campaignID: id, publishedVersion: version)' in public_content
public_action = block_from(report_source, 'struct PublicContentSafetyReportButton: View')
assert public_action.index('CosignBackend.publicContentReportingEnabled') < public_action.index('content.target(ownerID: ownerID)') < public_action.index('if target.isValid') < public_action.index('presentedTarget = target')
assert public_action.index('guard ContentSafetyReportService.currentOwnerID == ownerID') < public_action.index('presentedTarget = target')
assert 'ContentSafetyReportSheet(target: target)' in public_action
assert '.onChange(of: content)' in public_action and 'presentedTarget = nil' in public_action
assert 'reportContent(' not in public_action and 'ContentSafetyReportStore.save(' not in public_action, \
    'A public report entry may only open the exact owner-bound report form.'

report_sheet = block_from(report_source, 'struct ContentSafetyReportSheet: View {')
restore_report = block_from(report_source, '@MainActor private func restore() async {')
assert restore_report.index('verifyOwner()') < restore_report.index('ContentSafetyReportStore.load(') < \
       restore_report.index('ContentSafetyReportService.reportReceipt(savedAttempt)') < \
       restore_report.index('finish(savedAttempt)'), \
    'Reopening a report checks the exact receipt before enabling another mutation.'
assert 'reportContent(' not in restore_report and 'ContentSafetyReportStore.save(' not in restore_report, \
    'Opening an existing or new report form must not submit or create a saved intent.'
submit_report = block_from(report_source, '@MainActor private func submit() async {')
saved_retry = submit_report[submit_report.index('if let savedAttempt {'):submit_report.index('        } else {', submit_report.index('if let savedAttempt {'))]
assert 'if try await ContentSafetyReportService.reportReceipt(attempt) != nil {' in saved_retry and \
       'finish(attempt)' in saved_retry and 'return' in saved_retry and \
       'The report status couldn’t be checked. Try again.' in saved_retry, \
    'A receipt confirms without resubmission, while a transient receipt error stops retry.'
assert 'reportContent(attempt)' not in saved_retry and \
       submit_report.index('reportReceipt(attempt)') < \
       submit_report.index('ContentSafetyReportService.reportContent(attempt)'), \
    'A saved report may dispatch only after its exact receipt returns no match.'
assert 'attempt = savedAttempt' in saved_retry and 'ContentSafetyReportStore.clear(' not in saved_retry, \
    'An exact saved report remains available when receipt lookup is uncertain.'
assert submit_report.index('ContentSafetyReportStore.save(attempt)') < \
       submit_report.index('ContentSafetyReportService.reportContent(attempt)')
assert submit_report.index('guard verifyOwner(), !Task.isCancelled else { return }') < \
       submit_report.index('ContentSafetyReportService.reportContent(attempt)'), \
    'The exact intent must be secured and the initiating owner rechecked before sending.'
ambiguous_report = submit_report[submit_report.index('        } catch {', submit_report.index('ContentSafetyReportService.reportContent(attempt)')):]
assert 'reportReceipt(attempt)' in ambiguous_report and \
       'Report status is unconfirmed. Retry the saved report.' in ambiguous_report and \
       'ContentSafetyReportStore.clear(' not in ambiguous_report and \
       'guard verifyOwner(), !Task.isCancelled else { return }' in ambiguous_report, \
    'An ambiguous RPC outcome must check its receipt and retain the exact attempt if still uncertain.'
assert 'guard verifyOwner(), !Task.isCancelled, savedAttempt == attempt else { return }' in report_sheet and \
       'ContentSafetyReportStore.clear(attempt)' in report_sheet, \
    'A positive receipt clears only the same owner-bound saved report.'
assert '.interactiveDismissDisabled(sending)' in report_sheet and \
       'guard verifyOwner(), !Task.isCancelled else { return }' in submit_report and \
       'guard verifyOwner(), !Task.isCancelled, savedAttempt == attempt else { return }' in report_sheet, \
    'Cancellation before dispatch and before cleanup must preserve the owner-bound saved intent.'

deal_report_action = block_from(deal_source, 'private func openMessageReport(_ message: DealMessage)')
for text in ('!message.sent_by_me', 'ContentSafetyReportService.currentOwnerID == userID',
             'kind: .dealMessage, ownerID: userID, contextID: dealID, messageID: message.message_id'):
    assert text in deal_report_action, f'Deal reports must bind the exact received deal message: {text}'
assert 'available: !message.sent_by_me && canReportMessages' in deal_source, \
    'Deal report menu is only attached to received content in an available deal context.'
room_report_action = block_from(room_source, 'private func openMessageReport(_ message: DealMessage)')
for text in ('!message.sent_by_me', 'ContentSafetyReportService.currentOwnerID == userID',
             'kind: .campaignMessage, ownerID: userID, contextID: campaignID, messageID: message.message_id'):
    assert text in room_report_action, f'Campaign Room reports must bind the exact received room message: {text}'
assert 'available: !message.sent_by_me && canReportMessages' in room_source, \
    'Campaign Room report menu is only attached to received content in the active channel context.'
for marker in (
    '@MainActor private func resetConversationState()',
    '@MainActor private func clearConversationForAccountSwitch()',
    '@MainActor private func hidePrivateConversationWhileInactive()',
    '@MainActor private func concealConversation()',
):
    assert 'messageReport = nil' in block_from(source, marker), \
        f'Private report sheet state must close on lifecycle/access reset: {marker}'

print("Creator friend conversation access-revocation, realtime, owner, composer, and accessibility checks passed.")
PY
