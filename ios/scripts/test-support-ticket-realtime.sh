#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/SupportTicketsView.swift"
service="$repo_root/ios/Cosign/Sources/SupportTicketsService.swift"
test="$repo_root/ios/Cosign/Tests/SupportTicketRealtimePolicyTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-support-ticket-realtime.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  printf '%s\n' 'struct PostgrestError: Error { let code: String? }'
  sed -n '/^enum SupportTicketMessageRole: String, Decodable {/,/^}/p' "$service"
  sed -n '/^struct SupportTicketMessage: Decodable, Identifiable {/,/^}/p' "$service"
  sed -n '/^struct SupportTicketMessageCursor: Equatable {/,/^}/p' "$service"
  sed -n '/^struct SupportTicketMessagePage {/,/^}/p' "$service"
  sed -n '/^enum SupportTicketServiceError: Error, Equatable {/,/^}/p' "$service"
  sed -n '/^enum SupportTicketOwnerIdentityPolicy {/,/^}/p' "$source"
  sed -n '/^enum SupportTicketActionCompletionPolicy {/,/^}/p' "$source"
  sed -n '/^enum SupportTicketConversationRealtimePolicy {/,/^}/p' "$source"
  sed -n '/^enum SupportTicketConversationHistoryPolicy {/,/^}/p' "$service"
} > "$test_dir/SupportTicketConversationRealtimePolicy.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/SupportTicketConversationRealtimePolicy.swift" \
  "$test" \
  -o "$test_dir/support-ticket-realtime-tests"
"$test_dir/support-ticket-realtime-tests"

python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
assert 'InAppNotificationRealtimeContract.topic(for: ownerID)' in source
assert 'broadcastStream(' in source
assert 'event: InAppNotificationRealtimeContract.event' in source
assert '.task(id: realtimeTaskKey) { await watchRealtimeUpdates() }' in source
assert '.task(id: realtimeTaskKey) { await refreshWhileActive() }' in source
assert '.task { await watchAuthChanges() }' in source
assert 'await refreshLatestSupportCase(ownerID: ownerID)' in source
assert 'isCurrentRealtimeOwner(ownerID)' in source
assert 'caseAccessConfirmed: caseAccessConfirmed' in source
conversation = source.split('struct SupportTicketConversationView: View {', 1)[1]
message_loader = conversation.split('private func loadMessages(before cursor:', 1)[1].split(
    'private func sendReply() async {', 1
)[0]
assert 'SupportTicketConversationHistoryPolicy.refreshedSnapshot(' in message_loader
assert 'through: messages.first?.pageCursor' in message_loader
assert message_loader.index('isCurrentConversationContext(', message_loader.index('try Task.checkCancellation()')) < message_loader.index('messages = page.items\n')
assert 'self.cursor = page.nextCursor' in message_loader and 'hasMore = page.hasMore' in message_loader
assert 'if let latestAttachments { attachments = latestAttachments }' in message_loader
assert 'clearUnavailableCase(message:' in message_loader and 'messages = []' not in message_loader
resume = conversation.split('private func resume()', 1)[1].split('private func reload()', 1)[0]
assert 'await refreshLatestSupportCase(ownerID: expectedUserID)' in resume and 'identityGeneration +=' not in resume
assert 'guard !refreshingCase, !busy' in resume
assert resume.index('guard currentSupportTicketOwnerID() == expectedOwnerID') < \
       resume.index('resetConversationIdentity()') < resume.index('guard !refreshingCase, !busy')
context = conversation.split('private func isCurrentConversationContext(', 1)[1].split('private func colorScheme', 1)[0]
assert 'currentSupportTicketOwnerID() == expectedUserID' in context
assert 'self.expectedOwnerID == expectedUserID' in context
support_list = source.split('struct SupportTicketConversationView: View {', 1)[0]
assert '.task { await watchAuthChanges() }' in support_list
assert 'private func watchAuthChanges() async {' in support_list
assert 'SupportTicketOwnerIdentityPolicy.requiresReset(' in support_list
assert 'historyGeneration += 1' in support_list and 'loadedUserID = nil' in support_list
assert 'tickets = []' in support_list and 'pending = nil' in support_list
print('Support ticket realtime wiring checks passed.')
PY
