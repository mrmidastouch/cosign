#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/DealConversationView.swift"
service="$repo_root/ios/Cosign/Sources/DealMessagesService.swift"
store="$repo_root/ios/Cosign/Sources/DealMessageAttemptStore.swift"

swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -frontend -parse "$view" "$service" "$store"

python3 - "$view" "$service" "$store" <<'PY'
from pathlib import Path
import sys

view, service, store = [Path(path).read_text() for path in sys.argv[1:]]

# A send confirmation reload is asynchronous. Its result and error must not
# overwrite state after the route or authenticated identity has changed.
refresh_start = view.index("@MainActor private func refresh() async {")
refresh_end = view.index("@MainActor private func loadMore() async {", refresh_start)
refresh = view[refresh_start:refresh_end]
assert "let result = try await page" in refresh and "let resolvedStage = try? await currentStage" in refresh, \
    "A stage projection failure must not suppress an independently authorized message page."
refresh_success_owner_check = refresh.index(
    "guard await authenticatedOwnerMatches(actorID) else {"
)
refresh_apply = refresh.index("publishHistory(mergedPage)")
assert refresh.index("let resolvedStage = try? await currentStage") < refresh_success_owner_check < refresh_apply, \
    "A conversation read must revalidate the authenticated owner after its RPCs and before applying private rows."
refresh_catch = refresh[refresh.rindex("} catch {"):]
assert "if let requestOwnerID," in refresh_catch
assert "!(await authenticatedOwnerMatches(requestOwnerID))" in refresh_catch
assert refresh_catch.index("authenticatedOwnerMatches(requestOwnerID)") < refresh_catch.index(
    "canPreserveLoadedConversation"
), "A switched or unverifiable owner must clear stale content instead of preserving it on a network error."

load_more_start = view.index("@MainActor private func loadMore() async {")
load_more_end = view.index("@MainActor private func send(retry: Bool) async {", load_more_start)
load_more = view[load_more_start:load_more_end]
assert "let requestedOwnerID = userID" in load_more
assert load_more.index("let page = try await DealMessagesService.list(") < load_more.index(
    "authenticatedOwnerMatches(requestedOwnerID)"
) < load_more.index("messages += page.messages"), \
    "Older-page results must be discarded if the authenticated owner changes during paging."

start = view.index("@MainActor private func confirmSend(")
end = view.index("@MainActor @discardableResult private func clearPendingAttempt(", start)
confirm = view[start:end]
reload = confirm.index("let page = try await DealMessagesService.latestPages(")
exact_receipt = confirm.index("let confirmation = try await DealMessagesService.confirmation(", reload)
assert "for: attempt, expectedOwnerID: userID, page: page" in confirm[exact_receipt:]
success_guard = confirm.index("guard isCurrentSendRequest(", exact_receipt)
success_owner = confirm.index("guard await authenticatedOwnerMatches(userID) else {", success_guard)
guard_after_owner = confirm.index("guard isCurrentSendRequest(", success_owner)
message_replace = confirm.index("publishHistory(mergedPage)", guard_after_owner)
message_confirmation = confirm.index("if case .committed = confirmation", message_replace)
finish = confirm.index("finishConfirmedAttempt(attempt, userID: userID)", message_confirmation)
catch_start = confirm.index("} catch {", reload)
failure_guard = confirm.index("guard isCurrentSendRequest(", catch_start)
failure_owner = confirm.index("guard await authenticatedOwnerMatches(userID) else {", failure_guard)
failure_guard_after_owner = confirm.index("guard isCurrentSendRequest(", failure_owner)
failure_notice = confirm.index('notice = "Message sent. Reload messages to confirm it appears."', catch_start)
assert reload < exact_receipt < success_guard < success_owner < guard_after_owner < message_replace \
    < message_confirmation < finish, \
    "Confirm the server readback before clearing the saved attempt or reporting the conversation synced."
assert catch_start < failure_guard < failure_owner < failure_guard_after_owner < failure_notice, \
    "A stale reload failure must not show feedback in the newly active conversation."
receipt_completion = confirm[confirm.index("private func finishConfirmedAttempt("):]
completion_guard = receipt_completion.index("guard isCurrentAttempt(attempt, userID: userID) else { return }")
clear_matching_draft = receipt_completion.index("try ConversationDraftStore.clear(")
assert completion_guard < receipt_completion.index("attempt.matchesDraft(existing)") < clear_matching_draft
assert clear_matching_draft < receipt_completion.index("if clearPendingAttempt(") < receipt_completion.index("notice = confirmation")
history = view[view.index("private func publishHistory("):view.index("private func authenticatedOwnerMatches(")]
assert "messages = page.messages" in history and "cursor = page.nextCursor" in history

helper_start = view.index("@MainActor private func isCurrentSendRequest(")
helper_end = view.index("private func dateLabel(", helper_start)
helper = view[helper_start:helper_end]
for invariant in (
    "requestedDealID: attempt.dealID",
    "activeDealID: activeDealID",
    "requestGeneration: request",
    "activeGeneration: sendGeneration",
    "self.userID == userID && loadedUserID == userID",
):
    assert invariant in helper, f"The stale send guard must verify {invariant}."

# Retries keep the original saved attempt (and therefore the same message ID/body).
assert "guard let pending else { return }\n            attempt = pending" in view
assert "DealMessagesService.send(\n                attempt, expectedOwnerID: userID\n            )" in view
assert "p_message_id: attempt.messageID" in service
assert "guard confirmedID == attempt.messageID" in service
service_send_start = service.index("static func send(")
service_send_end = service.index("static func dateLabel(", service_send_start)
service_send = service[service_send_start:service_send_end]
assert service_send.index("ownerRequestContext(expectedOwnerID: expectedOwnerID)") < service_send.index(
    '.rpc("send_deal_private_message"'
) < service_send.index("verifyOwner(context, expectedOwnerID: expectedOwnerID)"), \
    "The service must bind the send RPC to the expected owner and verify ownership again after sending."
send_start = view.index("@MainActor private func send(retry: Bool) async {")
send_end = view.index("@MainActor private func confirmSend(", send_start)
send = view[send_start:send_end]
first_auth_check = send.index("await authenticatedOwnerMatches(userID)")
send_reservation = send.index("sending = true")
body_snapshot = send.index("let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)")
retry_snapshot = send.index("attempt = pending")
assert body_snapshot < send_reservation < first_auth_check, \
    "Capture the submitted text and reserve the composer before awaiting auth, so text cannot change under a send."
assert retry_snapshot < send_reservation < first_auth_check, \
    "Reserve an uncertain retry before awaiting auth, preventing rapid taps from starting parallel retries."
assert send.index("guard await authenticatedOwnerMatches(userID) else {") < send.index(
    "DealMessageAttemptStore.save(attempt, userID: userID)"
), "Do not save or start a send under an owner who is no longer authenticated."
send_call = send.index("DealMessagesService.send(")
assert send.index("authenticatedOwnerMatches(userID)", send.index("DealMessageAttemptStore.save")) < send_call, \
    "Recheck the owner immediately before sending the message RPC."
assert send_call < send.index(
    "authenticatedOwnerMatches(userID)", send_call
), "A send result must not be applied to a different signed-in account."

clear_attempt_start = view.index("@MainActor @discardableResult private func clearPendingAttempt(")
clear_attempt = view[clear_attempt_start:view.index("@MainActor private func scheduleConversationDraftSave(", clear_attempt_start)]
assert clear_attempt.index("owner == self.userID, owner == loadedUserID") < clear_attempt.index("attempt.dealID == dealID") < \
       clear_attempt.index("try DealMessageAttemptStore.clear(attempt, userID: owner)")

# Keep local uncertain attempts scoped to both the signed-in user and deal.
assert '"\\(userID.uuidString.lowercased()):\\(dealID.uuidString.lowercased())"' in store
assert "attempt.dealID == dealID" in store
assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in store

# Keep the UI limit aligned with the service's Unicode-scalar validation and
# expose the over-limit state before the user taps Send.
assert "draft.unicodeScalars.count > DealConversationComposerPolicy.maximumMessageUnicodeScalars" in view
assert ".accessibilityHint(draftExceedsLimit" in view
composer = view[view.index("private var composer: some View {"):view.index("@MainActor private func refresh() async {", view.index("private var composer: some View {"))]
composer_normalized = " ".join(composer.split())
assert ".disabled(!canSubmitNewMessage)" in composer and \
       "canSubmitNewMessage ? Color.white : muted" in composer and \
       "canSubmitNewMessage ? CosignTheme.purple" in composer_normalized and \
       "dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface" in composer and \
       ".accessibilityHint(sendMessageAccessibilityHint)" in composer, \
       "The disabled Send button must look and sound disabled using the same state as its action gate."
policy_start = view.index("enum DealConversationComposerPolicy {")
policy_end = view.index("enum DealMessageRealtimeContract", policy_start)
composer_policy = view[policy_start:policy_end]
assert "static let maximumMessageUnicodeScalars = 4_000" in composer_policy and \
       "static func canSubmitDraft(conversationCanSend: Bool, draft: String) -> Bool" in composer_policy and \
       "!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty" in composer_policy, \
       "Button availability must reject empty and over-limit drafts through the tested composer policy."
assert 'Text("Message exceeds 4,000 characters.")' in view

# The header keeps real deal context visible, while compact empty/retry states
# avoid repeating the same notice and distinguish an in-flight send from an
# uncertain result.
assert "if let stageContextLabel" in view
assert "stageContextBadge(stageContextLabel)" in view
status_badge_start = view.index("private func stageContextBadge(_ label: String)")
status_badge_end = view.index("@MainActor private func scheduleRealtimeRefresh()", status_badge_start)
status_badge = view[status_badge_start:status_badge_end]
assert 'accessibilityLabel("Deal status: \\(label)")' in status_badge
assert "dynamicTypeSize.isAccessibilitySize ? nil : 2" in view
assert 'Text("Use this thread for campaign questions and updates.")' in view
assert "if let notice, pending == nil" in view
assert 'sending\n                        ? "Sending message…"' in view
assert 'Text(sending ? "Sending message" : "Retry same message")' in view
assert "conversationMark" not in view

print("Deal conversation stale-send, retry identity, and private attempt checks passed.")
PY
