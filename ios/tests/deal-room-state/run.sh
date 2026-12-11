#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-room-state.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/DealConversationView.swift"
service_source="$repo_root/ios/Cosign/Sources/DealMessagesService.swift"
brand_inbox_source="$repo_root/ios/Cosign/Sources/BrandPrivateInboxView.swift"
policy_source="$test_dir/DealConversationRoutePolicy.swift"
{
    printf '%s\n' 'import Foundation'
    sed -n '/^struct DealMessageLink: Equatable {/,/^}/p' "$view_source"
    sed -n '/^enum DealMessageLinkPolicy {/,/^}/p' "$view_source"
    sed -n '/^enum DealConversationRoutePolicy {/,/^}/p' "$view_source"
    sed -n '/^enum DealConversationCampaignTitlePresentation {/,/^}/p' "$view_source"
    sed -n '/^enum DealConversationComposerPolicy {/,/^}/p' "$view_source"
    sed -n '/^enum DealConversationRealtimeRefreshPolicy {/,/^}/p' "$view_source"
    sed -n '/^enum DealMessageAttemptPresentationPolicy {/,/^}/p' "$view_source"
    sed -n '/^enum DealConversationScrollFollowPolicy {/,/^}/p' "$view_source"
    sed -n '/^struct DealMessageAttempt: Codable, Equatable {/,/^}/p' "$service_source"
    sed -n '/^enum DealMessageRetryPolicy {/,/^}/p' "$service_source"
} > "$policy_source"

grep -Fq '.task(id: realtimeTaskKey)' "$view_source"
grep -Fq 'resetForDealChange(to: newDealID)' "$view_source"
grep -Fq 'scheduleRealtimeRefresh()' "$view_source"
grep -Fq 'await flushPendingRealtimeRefresh()' "$view_source"
grep -Fq '.submitLabel(.send)' "$view_source"
grep -Fq '.onSubmit {' "$view_source"
grep -Fq 'TextField("Message", text: Binding(get: { draft }, set: { value in' "$view_source"
grep -Fq 'DealMessageAttemptStore.save(attempt, userID: userID)' "$view_source"
grep -Fq 'attempt = pending' "$view_source"
grep -Fq 'get_my_deal_private_send_receipt' "$service_source"
grep -Fq 'attempt, expectedOwnerID: userID' "$view_source"
grep -Fq 'DealMessageRetryPolicy.mayFallbackToPinnedSend(' "$view_source"
grep -Fq 'authorizationWasRejected: authorizationWasRejected' "$view_source"
grep -Fq 'recoveryStateWasInvalid: recoveryStateWasInvalid' "$view_source"
grep -Fq 'pendingMessageBubble(pending)' "$view_source"
grep -Fq 'Text(DealMessageLinkPolicy.attributedText(in: message.body))' "$view_source"
grep -Fq 'Text(DealMessageLinkPolicy.attributedText(in: attempt.body))' "$view_source"
grep -Fq '.accessibilityElement(children: .contain)' "$view_source"
grep -Fq 'loadedMessageIDs: Set(messages.map(\.message_id))' "$view_source"
grep -Fq 'DealConversationRealtimeRefreshPolicy.isLoadedOwner(' "$view_source"
grep -Fq 'DealConversationRealtimeRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(' "$view_source"
grep -Fq 'DealConversationRealtimeRefreshPolicy.shouldRunFallbackRefresh(' "$view_source"
grep -Fq '.messageRefreshFallbackNanoseconds' "$view_source"
grep -Fq '.realtimeReconnectGraceNanoseconds' "$view_source"
grep -Fq 'currentOwnerID == ownerID' "$view_source"
grep -Fq 'config.isPrivate = true' "$view_source"
grep -Fq 'try await channel.subscribeWithError()' "$view_source"
grep -Fq 'Message not confirmed. Retry the same message.' "$view_source"
grep -Fq 'Message sent. Reload messages to confirm it appears.' "$view_source"
grep -Fq 'if let attempt = pending, !sending {' "$view_source"
grep -Fq 'Text(ownerIsVerified' "$view_source"
grep -Fq 'hasLoadedConversation, !loading, !failed' "$view_source"
grep -Fq 'guard activeDealID == dealID, !confirmedWithdrawal, !sending, !recoveryBlocked,' "$view_source"
grep -Fq 'forceReadOnly || withdrawnDealID == dealID' "$view_source"
python3 - "$view_source" "$brand_inbox_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
brand_inbox = Path(sys.argv[2]).read_text()
body = source[source.index('    var body: some View {'):source.index('    private var conversationHeader: some View {')]
normalized_body = " ".join(body.split())
publish_start = source.index('@MainActor private func publishHistory(')
publish_end = source.index('@MainActor private func authenticatedOwnerMatches', publish_start)
publish = source[publish_start:publish_end]
assert 'onPreferenceChange(DealConversationBottomPositionPreferenceKey.self)' in body and \
       'bottomY <= scrollViewport.size.height + DealConversationScrollFollowPolicy.latestMessageBottomThreshold' in normalized_body and \
       'isNearBottom: conversationIsNearBottom' in publish, \
    "Realtime message updates should follow only while the reader is near the latest message."
assert publish.index('DealConversationScrollFollowPolicy.shouldFollowLatest(') < publish.index('messages = page.messages'), \
    "Follow intent must be captured before inserting a message changes the viewport measurement."
message_follow_start = body.index('.onChange(of: messages.first?.message_id)')
message_follow_end = body.index('.onChange(of: pending?.messageID)', message_follow_start)
message_follow = body[message_follow_start:message_follow_end]
assert 'messageToFollow == newID' in message_follow and \
       'proxy.scrollTo("conversation-bottom", anchor: .bottom)' in message_follow, \
    "Latest-message updates should use the conditional follow policy while retaining initial scroll behavior."
pending_follow_start = body.index('.onChange(of: pending?.messageID)')
focus_follow_start = body.index('.onChange(of: composerFocused)', pending_follow_start)
assert 'proxy.scrollTo("conversation-bottom", anchor: .bottom)' in body[pending_follow_start:focus_follow_start] and \
       'proxy.scrollTo("conversation-bottom", anchor: .bottom)' in body[focus_follow_start:], \
    "A local send and focusing the composer must continue to scroll to the latest message."
assert 'if !loading && !failed' not in body and \
       'if !accessDenied && mayPresentNoticeConversation {\n                Divider()\n                composer' in body, \
    "The composer stays visible during ordinary loading or retry once a notice conversation is authorized."
clear_attempt_start = source.index('private func clearPendingAttempt(')
clear_attempt_end = source.index('private func scheduleConversationDraftSave(', clear_attempt_start)
clear_attempt = source[clear_attempt_start:clear_attempt_end]
assert 'preserveFilteredDraft: filtered' in source and \
       clear_attempt.index('try ConversationDraftStore.save(draftToEdit') < \
       clear_attempt.index('try DealMessageAttemptStore.clear(attempt'), \
    "A filtered message must become a durable editable draft before clearing its send attempt."
header = source[source.index('    private var conversationHeader: some View {'):source.index('    @MainActor private func resetForDealChange(')]
assert '.padding(.top,' not in header, \
    "The conversation header must not add an extra gap beneath its navigation bar."
campaign_title_start = header.index('Text(DealConversationCampaignTitlePresentation.displayTitle(campaignTitle))')
campaign_title_end = header.index('.accessibilityLabel("Campaign:', campaign_title_start)
campaign_title = header[campaign_title_start:campaign_title_end]
assert '.lineLimit(' not in campaign_title and \
       '.fixedSize(horizontal: false, vertical: true)' in campaign_title and \
       'Text(DealConversationCampaignTitlePresentation.displayTitle(campaignTitle))' in campaign_title, \
    "Long campaign titles in the deal header must wrap fully instead of truncating at standard text sizes."
assert '.accessibilityLabel("Campaign: \\(campaignTitle)")' in header, \
    "Campaign date typography must not change the accessible campaign title."
title_label = source[source.index('    private var campaignTitleLabel: some View {'):source.index('    @MainActor private func resetForDealChange(')]
assert 'if dynamicTypeSize.isAccessibilitySize' in title_label and \
       'DealConversationCampaignTitlePresentation.accessibilityDateParts(campaignTitle)' in title_label and \
       '.lineLimit(1)' in title_label and '.minimumScaleFactor(0.82)' in title_label and \
       '.accessibilityLabel("Campaign: \\(campaignTitle)")' in title_label, \
    "Accessibility conversation headers must keep the ISO date together while preserving its full VoiceOver label."
metadata_start = source.index('private func messageMetadata(_ message: DealMessage)')
metadata_end = source.index('private func statePanel<Content: View>', metadata_start)
metadata = source[metadata_start:metadata_end]
assert 'ViewThatFits(in: .horizontal)' in metadata and \
       '.fixedSize(horizontal: true, vertical: false)' in metadata and \
       '.fixedSize(horizontal: false, vertical: true)' in metadata, \
    "Long counterparty names beside incoming-message dates must switch to a fully wrapping stacked fallback."
inbox_start = brand_inbox.index('@ViewBuilder private func categorySection(')
inbox_end = brand_inbox.index('private var inboxDivider', inbox_start)
campaign_section = brand_inbox[inbox_start:inbox_end]
inbox_title_start = campaign_section.index('Text(campaignTitle)')
inbox_title_end = campaign_section.index('.fixedSize(horizontal: false, vertical: true)', inbox_title_start)
inbox_title = campaign_section[inbox_title_start:inbox_title_end]
assert '.lineLimit(' not in inbox_title, \
    "Campaign titles in the Brand private inbox must wrap fully instead of truncating at two lines."
assert '.padding(.vertical, 18)' in body and \
       'if dynamicTypeSize.isAccessibilitySize && !accessDenied && mayPresentNoticeConversation { conversationHeader' in normalized_body and \
       'if !dynamicTypeSize.isAccessibilitySize && !accessDenied && mayPresentNoticeConversation { conversationHeader' in normalized_body, \
    "Conversation should keep one scroll-content inset at accessibility sizes and the separate standard header."
composer = source[source.index('    private var composer: some View {'):source.index('    @MainActor private func refresh() async {')]
composer_normalized = " ".join(composer.split())
assert '.disabled(!canEditDraft)' in composer, \
    "Draft editing must wait for a verified owner and respect pending/read-only states."
assert '.disabled(!canSubmitNewMessage)' in composer and \
    'canSubmitNewMessage ? Color.white : muted' in composer and \
    'canSubmitNewMessage ? CosignTheme.purple' in composer_normalized and \
    'dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface' in composer and \
    '.accessibilityHint(sendMessageAccessibilityHint)' in composer, \
    "Sending must remain disabled until the authorized history load is complete."
confirm = source.index("@MainActor private func confirmSend(")
next_method = source.index("@MainActor @discardableResult private func clearPendingAttempt(", confirm)
send_confirmation = source[confirm:next_method]
assert "DealMessagesService.latestPages(" in send_confirmation and \
       "DealMessageHistoryRefresh.merging(" in send_confirmation, \
    "confirming a new message must merge into older history already loaded"
assert "publishHistory(mergedPage)" in send_confirmation and "cursor = page.nextCursor" in publish, \
    "sending must retain the older pagination cursor when older messages are loaded"
PY
grep -Fq 'guard confirmedID == attempt.messageID' "$service_source"
grep -Fq 'attempt.body.unicodeScalars.count <= 4000' "$service_source"
grep -Fq 'attempt.dealID == dealID' "$repo_root/ios/Cosign/Sources/DealMessageAttemptStore.swift"
grep -Fq 'kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly' "$repo_root/ios/Cosign/Sources/DealMessageAttemptStore.swift"

python3 - "$view_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
save = source.index("DealMessageAttemptStore.save(attempt, userID: userID)")
send = source.index("DealMessagesService.send(")
assert save < send, "the message attempt must be durable before the network send"
retry = source.index("if retry {", source.index("@MainActor private func send(retry: Bool)"))
preflight = source.index("let confirmation = try await DealMessagesService.confirmation(", retry)
resend = source.index("DealMessagesService.send(", retry)
assert retry < preflight < resend, "retry must check for an already-committed message before resending"
assert "attempt = pending" in source[retry:preflight], "retry must preserve the pending attempt ID and body"
fallback = source.index("DealMessageRetryPolicy.mayFallbackToPinnedSend(", preflight)
assert preflight < fallback < resend, "history-read failure must pass owner/deal/auth checks before idempotent fallback"
assert source.index("isCurrentAttempt(attempt, userID: userID)", preflight) < fallback, \
    "a saved deal message must stay pinned to its original attempt before fallback"
refresh = source[source.index("@MainActor private func refresh()"):
                 source.index("@MainActor private func loadMore()")]
assert "for: attempt, expectedOwnerID: actorID, page: result" in refresh
assert refresh.index("if isCurrentAttempt(attempt, userID: actorID), !sending") < \
       refresh.index("finishConfirmedAttempt(attempt, userID: actorID)"), \
    "a delayed confirmation must still belong to the active owner, deal, and attempt"
confirm = source.index("@MainActor private func confirmSend(")
assert source.index("if case .committed = confirmation", confirm) < \
       source.index("finishConfirmedAttempt(attempt, userID: userID)", confirm), \
    "confirmed message state must be read back before its retry record is cleared"
finish = source.index("@MainActor private func finishConfirmedAttempt(")
clear = source.index("clearPendingAttempt(", finish)
assert "attempt.matchesDraft(existing)" in source[finish:clear] and \
       "if draft.isEmpty || attempt.matchesDraft(draft)" in source[finish:clear], \
    "receipt cleanup must preserve a distinct local draft"
assert "DealMessageAttemptStore.clear(attempt, userID: owner)" in source[clear:], \
    "receipt cleanup must delete only the confirmed attempt"
PY

swift_compiler=$(xcrun --find swiftc)
for source_file in \
    "$view_source" \
    "$service_source" \
    "$brand_inbox_source" \
    "$repo_root/ios/Cosign/Sources/DealMessageAttemptStore.swift"; do
    "$swift_compiler" -parse "$source_file"
done

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" \
    "$repo_root/ios/tests/deal-room-state/DealConversationRoutePolicyTests.swift" \
    -o "$test_dir/deal-conversation-route-tests"
"$test_dir/deal-conversation-route-tests"
