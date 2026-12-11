#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/CampaignRoomView.swift"
service="$repo_root/ios/Cosign/Sources/CampaignRoomService.swift"
deal_view="$repo_root/ios/Cosign/Sources/DealConversationView.swift"
inbox_view="$repo_root/ios/Cosign/Sources/BrandPrivateInboxView.swift"

xcrun swiftc -frontend -parse "$view" "$service" "$deal_view" "$inbox_view"

python3 - "$view" "$service" "$deal_view" "$inbox_view" <<'PY'
from pathlib import Path
import sys

view, service, deal_view, inbox_view = map(lambda path: Path(path).read_text(), sys.argv[1:])

room_load_start = view.index("@MainActor private func load() async {")
room_load_end = view.index("@MainActor private func loadChannel(", room_load_start)
room_load = view[room_load_start:room_load_end]
assert "guard let actorID = try CosignBackend.client.auth.currentSession?.user.id else {" in room_load
assert "throw CampaignRoomError.ownerChanged" in room_load
assert "CosignBackend.client.auth.user()" not in room_load, \
    "Realtime room refresh should not add a remote Auth request before its authorized message read."

assert 'initialChannel: CampaignRoomChannel? = nil' in view
assert 'case .main: .main' in view and '_tab = State(initialValue: initialTab)' in view
brand_room_entry = inbox_view.split('CampaignRoomView(\n', 1)[1].split('\n                                    )', 1)[0]
assert 'initialChannel: .main' in brand_room_entry, \
    "Brand Inbox must open the shared room on chat with its composer available."

composer_start = view.index("@ViewBuilder private func messageComposerControls(")
composer_end = view.index("@MainActor private func load() async {", composer_start)
composer = view[composer_start:composer_end]
assert ".submitLabel(.send)" in composer
assert ".onSubmit { Task { await send(retry: false) } }" in composer, \
    "The keyboard Send action must use the same message send path as the button."
assert ".foregroundStyle(ink)" in composer and ".tint(accent)" in composer, \
    "Typed message text and insertion point must use the current appearance palette."
assert "draft.unicodeScalars.count > 4000" in view
assert ".disabled(sending || draftExceedsLimit ||" in composer, \
    "An over-limit draft must not leave an enabled send button."
assert 'Text("Message exceeds 4,000 characters.")' in composer, \
    "The character limit must be visible while typing."
assert "if draftExceedsLimit {" in composer and composer.count("messageLengthWarning") == 3, \
    "The limit warning must appear at standard and accessibility text sizes."

channel_start = view.index("private var channelContent: some View {")
channel_end = view.index("private func messageBubble(", channel_start)
channel = view[channel_start:channel_end]
assert "localEchoBubble(attempt)" in channel
assert "visibleLocalEcho" in channel

send_start = view.index("@MainActor private func send(retry: Bool) async {")
send_end = view.index("@MainActor private func confirmSend(", send_start)
send = view[send_start:send_end]
assert send.index("CampaignRoomAttemptStore.save(attempt, userID: userID)") < send.index(
    "pending = attempt"
) < send.index("CampaignRoomService.send("), \
    "Persist the same message ID/body and show its local echo before awaiting the server."
assert send.index("sending = true") < send.index("await authenticatedOwnerMatches(userID)")
assert send.index("await authenticatedOwnerMatches(userID)") < send.index(
    "CampaignRoomAttemptStore.save(attempt, userID: userID)"
), "Do not persist a new retry under an owner who is no longer authenticated."
send_call = send.index("CampaignRoomService.send(")
assert "attempt, expectedOwnerID: userID" in send[send_call:send_call + 120]
assert send.rfind("await authenticatedOwnerMatches(userID)", 0, send_call) != -1, \
    "Revalidate the active owner immediately before the room message RPC."
assert "catch CampaignRoomError.ownerChanged" in send and \
    "await reloadForCurrentOwner()" in send, \
    "If the service detects an account switch, reload without applying the send to the new account."
service_send_start = service.index("static func send(")
service_send_end = service.index("private static func validTimestamp", service_send_start)
service_send = service[service_send_start:service_send_end]
send_context = service_send.index(
    "let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)"
)
send_rpc = service_send.index('.rpc("send_campaign_room_message"')
assert send_context < send_rpc < service_send.index(
    "try verifyOwner(context, expectedOwnerID: expectedOwnerID)", send_rpc
), "The service must pin the expected owner before and after the send RPC."
room_list_start = service.index("static func list(")
room_list_end = service.index("static func send(", room_list_start)
room_list = service[room_list_start:room_list_end]
list_context = room_list.index(
    "let context = try await ownerRequestContext(expectedOwnerID: expectedOwnerID)"
)
list_rpc = room_list.index('.rpc("list_campaign_room_messages"')
assert list_context < list_rpc < room_list.index(
    "try verifyOwner(context, expectedOwnerID: expectedOwnerID)", list_rpc
), "Room pages must validate the expected owner before and after the message RPC."
for call in view.split("CampaignRoomService.list(")[1:]:
    call_args = call.split(")", 1)[0]
    assert "expectedOwnerID:" in call_args, \
        "Every room read, pagination, and send-recovery lookup needs an owner binding."
confirm_start = view.index("@MainActor private func confirmSend(")
confirm_end = view.index("@MainActor @discardableResult private func clearPendingAttempt(", confirm_start)
confirm = view[confirm_start:confirm_end]
assert confirm.index("authenticatedOwnerMatches(userID)") < confirm.index(
    "attemptConfirmed = true"
), "Do not mark or clear a send attempt after the authenticated owner changes."
assert "channel: channel, body: body" in send
assert "attempt.body == trimmed" in service
assert "guard confirmedID == attempt.messageID" in service

deal_composer_start = deal_view.index("private var composer: some View {")
deal_composer_end = deal_view.index("@MainActor private func refresh() async {", deal_composer_start)
deal_composer = deal_view[deal_composer_start:deal_composer_end]
deal_input = deal_composer.split('TextField("Message", text:', 1)[1].split('.lineLimit(1...4)', 1)[0]
assert 'Binding(get: { draft }' in deal_input and 'axis: .vertical' in deal_input
assert 'guard canEditDraft else { return }' in deal_input and 'draft = value' in deal_input
assert ".foregroundStyle(ink)" in deal_composer and ".tint(accent)" in deal_composer
assert ".submitLabel(.send)" in deal_composer and "await send(retry: false)" in deal_composer
assert "pendingMessageBubble(pending)" in deal_view, \
    "A send must immediately echo its pinned body in the visible conversation."

print("Native campaign and deal composer send, contrast, local echo, and retry checks passed.")
PY
