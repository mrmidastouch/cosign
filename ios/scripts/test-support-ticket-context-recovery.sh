#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/SupportTicketsView.swift"
service="$repo_root/ios/Cosign/Sources/SupportTicketsService.swift"
store="$repo_root/ios/Cosign/Sources/SupportTicketAttemptStore.swift"
role_desk="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
notification_view="$repo_root/ios/Cosign/Sources/InAppNotificationsView.swift"

swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -frontend -parse "$view" "$service" "$store" "$role_desk" "$notification_view"

python3 - "$view" "$service" "$store" "$role_desk" "$notification_view" <<'PY'
from pathlib import Path
import sys

view, service, store, role_desk, notification_view = [Path(path).read_text() for path in sys.argv[1:]]

def section(source: str, start: str, end: str) -> str:
    first = source.index(start)
    return source[first:source.index(end, first)]

# A retry saved by the contact form must never appear as a bug report (or
# vice versa): the mode is persisted locally, with a compatibility inference
# for old reports created before this field existed.
create_attempt = section(service, "enum SupportTicketComposeMode:", "struct SupportTicketReplyAttempt:")
assert "let composeMode: SupportTicketComposeMode" in create_attempt
assert "decodeIfPresent(SupportTicketComposeMode.self, forKey: .composeMode)" in create_attempt
assert "SupportTicketComposeMode.legacy(category: category, subject: subject)" in create_attempt
assert 'subject.hasPrefix("Bug: ") ? .bugReport : .contact' in create_attempt
assert "composeMode: SupportTicketComposeMode = .contact" in create_attempt

# The list view watches owner changes independently of scene transitions. It
# clears cached cases before reloading so a same-screen account switch cannot
# leave the previous owner's ticket rows visible.
list_view = section(view, "struct SupportTicketsView: View {", "struct SupportTicketConversationView: View {")
list_init = section(list_view, "    init(", "    private var dark:")
assert "mode: SupportTicketComposeMode = .contact" in list_init
assert "showsOpenCasesOnly: Bool = false" in list_init and "self.showsOpenCasesOnly = showsOpenCasesOnly" in list_init
assert "if showsOpenCasesOnly { return \"Open support cases\" }" in list_view
assert 'return mode == .bugReport ? "Report a bug" : "Contact support"' in list_view
assert "if mode == .contact || showsOpenCasesOnly { caseHistory }" in list_view
ordinary_compose = section(list_view, "if !showsOpenCasesOnly {", "if mode == .contact || showsOpenCasesOnly { caseHistory }")
assert "composeForm" in ordinary_compose and "createAttemptRestoreCard" in ordinary_compose
compose_keyboard = section(list_view, "private var shouldPinKeyboardActions:", "private var pageTitle:")
assert "!showsOpenCasesOnly && focusedComposeField != nil" in compose_keyboard
case_history = section(list_view, "private var caseHistory: some View", "private var caseHistoryHeader:")
assert "showsOpenCasesOnly ? tickets.filter { $0.status != .resolved } : tickets" in case_history
assert "ForEach(visibleCases)" in case_history
assert 'hasMore ? "Load older cases to keep checking for open cases." : "No open support cases."' in case_history
assert "\n            if visibleCases.isEmpty {" in case_history and "\n            if hasMore {" in case_history, \
    "When the first page is fully resolved, the visible list is empty but older cases must still be reachable."
assert "await refresh(before: cursor, append: true)" in case_history
assert "let historyOwnerID = loadedUserID" in case_history and "historyOwnerID == userID" not in case_history
assert "historyOwnerID == currentSupportTicketOwnerID()" in case_history
assert "ticket: ticket, appearance: appearance, expectedOwnerID: historyOwnerID" in case_history
assert "currentSupportTicketOwnerID() == requestedTicketForNavigation.ownerID" in list_view
assert "ticket: requestedTicketForNavigation.ticket, appearance: appearance," in list_view
assert "expectedOwnerID: requestedTicketForNavigation.ownerID" in list_view
notice_route = section(notification_view, "case .supportTicket(let ticketID):", "private func dealCompletionDestination(")
assert notice_route.index("if let listOwnerID") < notice_route.index(
    "SupportTicketsView(appearance: .system, initialTicketID: ticketID, linkedOwnerID: listOwnerID)"
)
assert ".task { await watchAuthChanges() }" in list_view
list_auth = section(list_view, "private func watchAuthChanges() async {", "private func refresh(before:")
assert "client.auth.authStateChanges" in list_auth
assert "SupportTicketOwnerIdentityPolicy.requiresReset(" in list_auth
assert "initializationGeneration += 1" in list_auth and "historyGeneration += 1" in list_auth
assert "createActionGeneration += 1" in list_auth and "isBusy = false" in list_auth
assert "tickets = []" in list_auth and "loadedUserID = nil" in list_auth
assert "if nextOwnerID != nil {\n                await initialize()" in list_auth

# Initialization generations prevent a slow auth lookup from restoring one
# account after a newer retry or foreground refresh has selected another.
assert "@State private var initializationGeneration = 0" in view
initialize = section(view, "private func initialize() async {", "private func refresh(")
assert "initializationGeneration += 1" in initialize
client_lookup = initialize.index("let client = try CosignBackend.client")
session_lookup = initialize.index("let session = try await client.auth.session", client_lookup)
auth_lookup = initialize.index("let actorID = session.user.id", session_lookup)
auth_guard = initialize.index("guard !Task.isCancelled, request == initializationGeneration else { return }", auth_lookup)
assert client_lookup < session_lookup < auth_lookup < auth_guard
hold_owner_guard = initialize.index("guard !showsOpenCasesOnly || linkedOwnerID == actorID,")
owner_apply = initialize.index("loadedUserID = actorID", hold_owner_guard)
assert auth_guard < hold_owner_guard < owner_apply
assert "linkedOwnerID == actorID && currentSupportTicketOwnerID() == actorID" in initialize[hold_owner_guard:owner_apply]
case_only_initialize = initialize[owner_apply:initialize.index(".supportAttachmentsAvailable", owner_apply)]
assert "if showsOpenCasesOnly {\n                await refresh()\n                return\n            }" in case_only_initialize, \
    "The pinned hold must load case history before any attachment policy or draft restoration work."
assert "if loadedUserID != actorID" in initialize and "tickets = []" in initialize
assert "SupportTicketAttemptStore.loadCreate(userID: actorID)" in initialize

# List refreshes and ticket creation cannot apply UI state to a different
# initialization context. Uncertain creates stay saved under the original user.
refresh = section(view, "private func refresh(before:", "private func submit() async {")
assert "let expectedUserID = userID, loadedUserID == userID" in refresh
assert "context == initializationGeneration" in refresh
assert "self.userID == expectedUserID, loadedUserID == expectedUserID" in refresh
# A failed refresh must leave already loaded cases and their pagination cursor
# visible to the same verified account. Initial-load failures naturally have
# no rows to preserve and continue to show the retry state.
assert "caseHistoryError = error.userMessage" in refresh
assert 'caseHistoryError = "Couldn’t load cases."' in refresh
assert "tickets = []" not in refresh and "hasMore = false" not in refresh
assert "expectedOwnerID: expectedUserID, before: append ? before : nil" in refresh
assert "tickets.append(contentsOf: page.items.filter" in refresh
assert "cursor = page.nextCursor" in refresh and "hasMore = page.hasMore" in refresh
list_mine = section(service, "static func listMine(", "static func listForStaff(")
assert list_mine.index("ownerRequestContext(expectedOwnerID: expectedOwnerID)") < \
       list_mine.index('context.requestClient\n                .rpc("list_my_support_tickets"') < \
       list_mine.index("try verifyOwner(context, expectedOwnerID: expectedOwnerID)")
assert "p_before_at: cursor?.updatedAt" in list_mine and "p_before_id: cursor?.ticketID" in list_mine
assert "SupportTicketPage(items: currentItems, hasMore: rows.count > 25, nextCursor: next)" in list_mine
submit = section(view, "private func submit() async {", "private func isCurrentContext(")
assert submit.index("guard !showsOpenCasesOnly,") < submit.index("SupportTicketAttemptStore.saveCreate(")
dispatch_guard = submit.index("guard isCurrentContext(context, userID: userID) else { return }")
create_call = submit.index("let result = try await SupportTicketsService.create(attempt, expectedOwnerID: userID)")
create_guard = submit.index("guard isCurrentContext(context, userID: userID) else { return }", create_call)
receipt = submit.index("receipt = result.ticket_id", create_call)
assert dispatch_guard < create_call < create_guard < receipt
assert "SupportTicketAttemptStore.saveCreate(attempt, userID: userID)" in submit
assert "if SupportTicketActionCompletionPolicy.shouldFinish(" in submit
assert "defer { isBusy = false }" not in submit
assert "@State private var createActionGeneration = 0" in list_view
assert 'if pendingAttemptCleanupRequired { return "Retry draft cleanup" }' in view
assert 'if pending != nil { return "Check submission" }' in view
assert 'return "Checks this saved request without creating a second case."' in view
assert 'return "Clears the rejected saved draft so you can edit and send it again."' in view
assert 'return "Add at least 10 characters to your message."' in view
assert 'return "Add a subject of at least 5 characters."' in view
assert 'Text("5–140 characters")' in view
assert "Don’t include passwords or payment or tax details." in view
assert "@State private var pendingRequestMode: SupportTicketComposeMode?" in view
assert "pendingRequestMode != mode" in view
assert "pendingRequestModeCard(pendingRequestMode)" in view
assert 'Text("A previous request still needs confirmation.")' in view
assert 'SupportTicketsView(appearance: appearance, mode: pendingMode)' in view
assert 'composeMode: mode' in submit
restore_attempt = section(
    initialize,
    "if let saved = try SupportTicketAttemptStore.loadCreate(userID: actorID)",
    "            await refresh()"
)
assert "if saved.composeMode == mode" in restore_attempt
assert "pendingRequestMode = saved.composeMode" in restore_attempt
assert "subject = \"\"" in restore_attempt and "bodyText = \"\"" in restore_attempt
assert "let cleanupStillNeeded = pendingAttemptCleanupRequired" in restore_attempt
assert "pending?.requestID == saved.requestID" in restore_attempt
assert 'Your last request may have reached support. Check the submission before sending another.' in restore_attempt

# If the server rejects a create but Keychain cleanup fails, the form must
# offer a local-only cleanup retry instead of resending a request known to be
# rejected. Cleanup remains scoped to the currently authenticated owner and
# the same pending request ID; editable text is retained afterward.
assert "pendingAttemptCleanupRequired = true" in submit
assert "This request wasn’t accepted. Clear its saved draft before trying again." in submit
cleanup = section(view, "private func retryPendingAttemptCleanup()", "private func isCurrentContext(")
assert "pendingAttemptCleanupRequired" in cleanup
assert "let ownerID = userID" in cleanup and "loadedUserID == ownerID" in cleanup
assert "SupportTicketAttemptStore.clearCreate(userID: ownerID)" in cleanup
assert "pending?.requestID == attempt.requestID" in cleanup
assert "Draft cleared. You can edit it and send again." in cleanup
assert "SupportTicketsService.create" not in cleanup
create_error_copy = section(view, "private func createErrorMessage(", "private func isCurrentContext(")
assert 'We couldn’t confirm whether support received this request. Tap Check submission to retry it.' in create_error_copy
assert 'Check the message details and try again.' in create_error_copy

# Case details remain hidden until the signed-in user successfully loads that
# ticket's server-authorized conversation. Every async result is identity-,
# ticket-, and generation-scoped; uncertain replies retain their request ID.
assert "@State private var identityGeneration = 0" in view
assert "@State private var replyActionGeneration = 0" in view
assert "@State private var caseAccessConfirmed = false" in view
assert "userID == loadedUserID, currentSupportTicketOwnerID() == userID, caseAccessConfirmed" in view
assert "init(ticket: SupportTicket, appearance: CosignAppearance, expectedOwnerID: UUID)" in view
assert "self.expectedOwnerID = expectedOwnerID" in view
conversation_init_start = view.rindex("private func initialize() async {")
conversation_init = view[conversation_init_start:view.index("private func resume() async {", conversation_init_start)]
conversation_client = conversation_init.index("let client = try CosignBackend.client")
conversation_session = conversation_init.index("let session = try await client.auth.session", conversation_client)
conversation_auth = conversation_init.index("let actorID = session.user.id", conversation_session)
conversation_guard = conversation_init.index("guard !Task.isCancelled, context == identityGeneration else { return }", conversation_auth)
assert conversation_client < conversation_session < conversation_auth < conversation_guard
conversation_pin = conversation_init.index("guard expectedOwnerID == actorID, currentSupportTicketOwnerID() == actorID")
conversation_owner_apply = conversation_init.index("loadedUserID = actorID", conversation_pin)
reply_restore = conversation_init.index("SupportTicketAttemptStore.loadReply(")
assert conversation_guard < conversation_pin < conversation_owner_apply < reply_restore, \
    "A pinned case must reject a replacement session before it loads case or local draft data."
assert "if loadedUserID != actorID" in conversation_init and "replyText = \"\"" in conversation_init
assert "loadedUserID = actorID" in conversation_init
assert "private func resume() async" in view and "isCurrentRealtimeOwner(expectedUserID)" in view

load_messages = section(view, "private func loadMessages(before cursor:", "private func sendReply() async {")
message_call = load_messages.index("let page = try await SupportTicketsService.messages(")
message_guard = load_messages.index("isCurrentConversationContext(context", message_call)
message_apply = load_messages.index("messages = page.items", message_call)
access_grant = load_messages.index("caseAccessConfirmed = true", message_call)
assert message_call < message_guard < message_apply < access_grant

send = section(view, "private func sendReply() async {", "private func isCurrentConversationContext(")
assert "caseAccessConfirmed" in send and "loadedUserID == userID" in send
assert "if SupportTicketActionCompletionPolicy.shouldFinish(" in send
assert "defer { busy = false }" not in send
reply_call = send.index("let result = try await SupportTicketsService.reply(")
reply_guard = send.index("isCurrentConversationContext(", reply_call)
attempt_cleanup = send.index("SupportTicketAttemptStore.clearReply(", reply_call)
assert reply_call < reply_guard < attempt_cleanup
assert "requestID: UUID()" in send and "SupportTicketAttemptStore.saveReply(attempt, userID: userID)" in send
reply_dispatch_guard = send.index("isCurrentConversationContext(")
assert reply_dispatch_guard < reply_call
assert "case signedInAccountChanged" in service
assert "case .invalidResult, .signedInAccountChanged, .retryable: false" in service
assert "let session = try await authClient.auth.session" in service
assert "session.user.id == expectedOwnerID" in service
assert "let requestClient = try CosignBackend.client(accessToken: session.accessToken)" in service
assert "try verifyOwner(context, expectedOwnerID: expectedOwnerID)" in service
assert "context.authClient.auth.currentSession?.user.id == expectedOwnerID" in service
lookup = section(service, "static func mine(ticketID:", "static func listForStaff(")
assert '.rpc("get_my_support_ticket", params: SupportTicketLookupParameters(p_ticket_id: ticketID))' in lookup
assert 'error.code == "PGRST202"' in lookup and 'findInHistory(ticketID: ticketID' in lookup
assert '$0.ticket_id == ticketID && validTicket($0)' in lookup
assert 'attachOwnerReviewStates(rows, context: context)' in lookup
resolve = section(view, "private func resolveInitialTicketIfNeeded(", "private func submit() async {")
assert 'SupportTicketsService.mine(ticketID: initialTicketID' in resolve and 'listMine' not in resolve
assert resolve.index('currentSupportTicketOwnerID() == expectedUserID') < resolve.index('showingRequestedTicket = true')
assert resolve.index('requestedTicketForNavigation = (ticket, expectedUserID)') < resolve.index('showingRequestedTicket = true')
refresh_case = section(view, "private func refreshTicket() async -> Bool {", "private func loadMessages(")
assert 'SupportTicketsService.mine(ticketID: requestedTicketID' in refresh_case and 'listMine' not in refresh_case
assert 'if latest.version >= ticket.version { ticket = latest }' in refresh_case
assert 'guard let latest else {\n                clearUnavailableCase' in refresh_case
first_failed_lookup = section(refresh_case, 'guard caseAccessConfirmed else {', 'notice = ("Couldn’t confirm this case’s latest status.')
assert 'conversationLoadError = "Couldn’t confirm access to this case. Try again."' in first_failed_lookup
assert 'return false' in first_failed_lookup
reload = section(view, 'private func reload() async {', 'private func refreshTicket() async -> Bool {')
assert reload.index('guard await refreshTicket() else { return }') < reload.index('await loadMessages()')

# Preserve the server-owned entitlement, RPC routing, expected-version checks,
# and account/ticket-scoped Keychain persistence.
availability = service[service.index("enum SupportTicketsAvailability {"):]
assert 'static var ready: Bool {' in availability
assert 'isAvailable(\n            info: Bundle.main.infoDictionary ?? [:],\n            productionAuthAvailable: CosignBackend.productionAuthAvailable' in availability
assert 'static var previewReady: Bool {' in availability
assert 'static func isAvailable(info: [String: Any], productionAuthAvailable: Bool) -> Bool' in availability
assert 'productionAuthAvailable && info["COSIGN_ENABLE_SUPPORT_TICKETS"] as? String == "YES"' in availability
assert 'return previewEnabled(info: info)' in availability
assert 'COSIGN_ENABLE_EMAIL_AUTH_PREVIEW' not in availability, \
    "In-app support must not depend on enabling email authentication UI."
for rpc in ("create_support_ticket", "list_my_support_tickets",
            "list_support_ticket_messages", "reply_to_support_ticket"):
    assert f'"{rpc}"' in service
assert "p_request_id: attempt.requestID" in service
assert "p_expected_version: attempt.expectedVersion" in service
assert '"\\(userID.uuidString.lowercased()):\\(ticketID.uuidString.lowercased())"' in store
assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in store

# The Support Center keeps its form and transcript as open sections instead
# of nesting every field and row in a separate card. Compact widths and
# accessibility text sizes stack controls before labels begin to collide.
assert view.count("@Environment(\\.dynamicTypeSize) private var dynamicTypeSize") == 2
assert view.count("@Environment(\\.horizontalSizeClass) private var horizontalSizeClass") == 2
assert view.count("horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize") == 2
assert "private var composeActions: some View" in view
assert "private var replyActions: some View" in view
assert "private func ticketRow(_ ticket: SupportTicket)" in view
assert "private func messageRow(_ message: SupportTicketMessage)" in view
screenshot_composer = section(
    view,
    "private var screenshotComposer: some View {",
    "@ViewBuilder\n    private var composeActions"
)
assert "if dynamicTypeSize.isAccessibilitySize {\n                    VStack(alignment: .leading, spacing: 4) {" in screenshot_composer and \
       "HStack(spacing: 8) {" in screenshot_composer, \
    "The selected-screenshot status and Remove action should stack at accessibility sizes only."
assert "screenshotReadyLabel(byteCount: screenshotByteCount)" in screenshot_composer and \
       "private func screenshotReadyLabel(byteCount: Int) -> some View" in view and \
       ".fixedSize(horizontal: false, vertical: true)" in section(
           view,
           "private func screenshotReadyLabel(byteCount: Int) -> some View",
           "private var removeScreenshotButton: some View"
       ), \
    "The attachment status must wrap vertically without changing its accessible label."
remove_screenshot = section(
    view,
    "private var removeScreenshotButton: some View",
    "@ViewBuilder\n    private var composeActions"
)
assert 'Button("Remove")' in remove_screenshot and \
       ".frame(minWidth: 44, minHeight: 44)" in remove_screenshot and \
       ".contentShape(Rectangle())" in remove_screenshot and \
       ".disabled(isBusy || pending != nil)" in remove_screenshot, \
    "The stacked and compact layouts must preserve the same 44pt Remove action and disabled gate."
conversation_view = section(view, "struct SupportTicketConversationView: View {", "private func parseDate(")
conversation_auth = section(conversation_view, "private func watchAuthChanges() async {", "private func watchRealtimeUpdates() async {")
assert "replyActionGeneration += 1" in conversation_auth and "busy = false" in conversation_auth
assert conversation_auth.index('resetConversationIdentity()') < conversation_auth.index('if nextOwnerID == expectedOwnerID')
reset = conversation_auth[conversation_auth.index('private func resetConversationIdentity()'):]
for cleared_state in ['caseAccessConfirmed = false', 'messages = []', 'attachments = []', 'replyText = ""', 'pending = nil']:
    assert cleared_state in reset
assert "replyActionGeneration += 1" in conversation_view[conversation_view.index(".onDisappear {"):]
assert "@FocusState private var replyFieldFocused: Bool" in conversation_view
assert ".scrollDismissesKeyboard(.interactively)" in conversation_view
assert 'Button("Done") { replyFieldFocused = false }' in conversation_view
assert 'accessibilityIdentifier("support.reply.keyboard-done")' in conversation_view
compose = section(view, "private var composeForm: some View {", "private var buttonTitle:")
assert "composeActions" in compose
assert ".background(surface, in: RoundedRectangle" not in compose
ticket_row = section(view, "private func ticketRow(", "private var unavailablePanel")
assert ".background(canvas, in: RoundedRectangle" not in ticket_row
conversation = section(view, "private var conversation: some View {", "private var conversationHeader:")
assert "Updating conversation…" in conversation
assert "messageRow(message)" in conversation
message_row = section(view, "private func messageRow(", "private var replyAttemptRestoreCard:")
assert ".background(" not in message_row
reply_composer = section(view, "private var replyComposer: some View {", "@MainActor\n    private func initialize()")
assert "replyActions" in reply_composer
assert ".focused($replyFieldFocused)" in reply_composer
assert 'accessibilityIdentifier("support.reply.editor")' in reply_composer
assert ".background(surface, in: RoundedRectangle" not in reply_composer
reply_send = section(view, "private var sendReplyButton: some View {", "@MainActor\n    private func initialize()")
assert 'accessibilityIdentifier("support.reply.send")' in reply_send
send_reply = section(view, "private func sendReply() async {", "private func isCurrentConversationContext(")
assert "replyFieldFocused = false" in send_reply
assert "caseAccessConfirmed" in view and "SupportTicketsService.messages" in view

print("Support ticket identity, access, retry, and server-routing checks passed.")
print("Support Center hierarchy, large-text layout, and state-presentation checks passed.")
PY

contact_policy="$repo_root/ios/Cosign/Sources/SupportTicketsService.swift"
python3 - "$view" "$contact_policy" "$role_desk" <<'PY'
from pathlib import Path
import sys

view = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()
role_desk = Path(sys.argv[3]).read_text()
unavailable = view[view.index("private var unavailablePanel: some View {"):]
unavailable = unavailable[:unavailable.index("private var accountRequiredPanel")]
assert 'supportEmailURL' not in service
assert 'mailto:' not in service
assert 'Email and push support are off while setup and acceptance are pending. Your message hasn’t been sent.' in unavailable
assert 'Link(destination:' not in unavailable
assert 'COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW' in service
creator_office = role_desk[role_desk.index("private struct CreatorOfficeView: View {"):]
creator_office = creator_office[:creator_office.index("private struct CreatorWalletView: View {")]
assert '"View in-app support availability."' in creator_office
assert 'supportEmailURL' not in role_desk
assert 'mailto:' not in role_desk
assert 'SupportTicketsView(appearance: appearance)' in creator_office
print("Creator Settings stays in-app with a clear disabled state until private support is enabled.")
PY

test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-support-contact.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
host_policy="$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift"
python3 - "$contact_policy" "$host_policy" "$test_dir/SupportTicketsAvailability.swift" <<'PY'
from pathlib import Path
import sys

service = Path(sys.argv[1]).read_text()
host_policy = Path(sys.argv[2]).read_text()
output = Path(sys.argv[3])

def declaration(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed declaration: {marker}")

output.write_text("\n\n".join((
    "import Foundation",
    host_policy,
    "enum CosignBackend { static var productionAuthAvailable: Bool { false } }",
    declaration(service, "enum SupportTicketsAvailability {"),
)))
PY
cat > "$test_dir/ContactFallbackTests.swift" <<'SWIFT'
import Foundation

@main
private enum ContactFallbackTests {
    static func main() {
        let projectURL = "https://hecmarjdbxnconcipnxp.supabase.co"
        var releaseInfo: [String: Any] = [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_ENABLE_IOS_WORKSPACES": "YES",
            "COSIGN_SUPABASE_URL": projectURL,
        ]
        let productionAuth = NativeWorkspaceAvailability.productionEnabled(
            info: releaseInfo, backendConfigured: true
        )
        precondition(productionAuth, "The fixture should represent validated Production Auth.")
        precondition(!SupportTicketsAvailability.isAvailable(
            info: releaseInfo, productionAuthAvailable: productionAuth
        ), "Private support must default off in Production.")

        releaseInfo["COSIGN_ENABLE_SUPPORT_TICKETS"] = "YES"
        precondition(SupportTicketsAvailability.isAvailable(
            info: releaseInfo, productionAuthAvailable: productionAuth
        ), "Exact support opt-in should work after validated Production Auth.")

        for value: Any in ["NO", "yes", true, 1] {
            var invalidOptIn = releaseInfo
            invalidOptIn["COSIGN_ENABLE_SUPPORT_TICKETS"] = value
            precondition(!SupportTicketsAvailability.isAvailable(
                info: invalidOptIn, productionAuthAvailable: productionAuth
            ), "Production support must require the exact YES string.")
        }

        var workspaceGateClosed = releaseInfo
        workspaceGateClosed["COSIGN_ENABLE_IOS_WORKSPACES"] = "NO"
        precondition(!SupportTicketsAvailability.isAvailable(
            info: workspaceGateClosed,
            productionAuthAvailable: NativeWorkspaceAvailability.productionEnabled(
                info: workspaceGateClosed, backendConfigured: true
            )
        ), "The feature opt-in must not bypass the Production workspace gate.")

        let incompleteClient = releaseInfo
        precondition(!SupportTicketsAvailability.isAvailable(
            info: incompleteClient,
            productionAuthAvailable: NativeWorkspaceAvailability.productionEnabled(
                info: incompleteClient, backendConfigured: false
            )
        ), "A missing configured Production client must deny the feature.")

        var wrongHost = releaseInfo
        wrongHost["COSIGN_SUPABASE_URL"] = "https://auth.join-cosign.com.attacker.example"
        precondition(!SupportTicketsAvailability.isAvailable(
            info: wrongHost,
            productionAuthAvailable: NativeWorkspaceAvailability.productionEnabled(
                info: wrongHost, backendConfigured: true
            )
        ), "A lookalike Production host must not enable private support.")

        var stagingInfo: [String: Any] = [
            "COSIGN_BACKEND_ENVIRONMENT": "staging",
            "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW": "YES",
            "COSIGN_ENABLE_SUPPORT_TICKETS": "NO",
            "COSIGN_SUPABASE_URL": "https://uezrfdruqotvwzlzglqi.supabase.co",
        ]
        precondition(SupportTicketsAvailability.isAvailable(
            info: stagingInfo, productionAuthAvailable: false
        ), "Staging uses its own Preview gate.")

        stagingInfo["COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW"] = "NO"
        stagingInfo["COSIGN_ENABLE_SUPPORT_TICKETS"] = "YES"
        precondition(!SupportTicketsAvailability.isAvailable(
            info: stagingInfo, productionAuthAvailable: true
        ), "A Production opt-in must not bypass the Staging Preview gate.")

        var productionPreviewOnly = releaseInfo
        productionPreviewOnly["COSIGN_ENABLE_SUPPORT_TICKETS"] = "NO"
        productionPreviewOnly["COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW"] = "YES"
        precondition(!SupportTicketsAvailability.isAvailable(
            info: productionPreviewOnly, productionAuthAvailable: productionAuth
        ), "A Preview flag must not open Production support.")

        var developmentInfo: [String: Any] = [
            "COSIGN_BACKEND_ENVIRONMENT": "development",
            "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW": "YES",
        ]
        precondition(SupportTicketsAvailability.isAvailable(
            info: developmentInfo, productionAuthAvailable: false
        ), "Development uses its own Preview gate.")
        developmentInfo["COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW"] = true
        precondition(SupportTicketsAvailability.isAvailable(
            info: developmentInfo, productionAuthAvailable: false
        ), "Preview switch accepts the plist Boolean true representation.")
        developmentInfo["COSIGN_BACKEND_ENVIRONMENT"] = "qa"
        precondition(!SupportTicketsAvailability.isAvailable(
            info: developmentInfo, productionAuthAvailable: true
        ), "Unsupported environments must not open private support.")

        print("Production and Preview support availability gates passed; outbound email remains disabled.")
    }
}
SWIFT
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/SupportTicketsAvailability.swift" \
    "$test_dir/ContactFallbackTests.swift" \
    -o "$test_dir/support-contact-tests"
"$test_dir/support-contact-tests"

read_setting() {
    setting_name="$1"
    settings_text="$2"
    printf '%s\n' "$settings_text" \
        | awk -v name="$setting_name" '$1 == name && $2 == "=" { print $3 }' \
        | sort -u
}

assert_setting() {
    setting_name="$1"
    expected="$2"
    settings_text="$3"
    actual=$(read_setting "$setting_name" "$settings_text")
    if [ "$actual" != "$expected" ]; then
        printf 'Expected %s=%s, got %s.\n' \
            "$setting_name" "$expected" "${actual:-unset}" >&2
        exit 1
    fi
}

project_file="$repo_root/ios/Cosign.xcodeproj"
release_settings=$(xcodebuild \
    -project "$project_file" -target Cosign -configuration Release \
    -sdk iphonesimulator -showBuildSettings 2>/dev/null)
assert_setting COSIGN_BACKEND_ENVIRONMENT production "$release_settings"
assert_setting COSIGN_ENABLE_SUPPORT_TICKETS NO "$release_settings"
assert_setting COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW NO "$release_settings"
assert_setting COSIGN_ENABLE_IOS_WORKSPACES NO "$release_settings"

release_opt_in_settings=$(xcodebuild \
    -project "$project_file" -target Cosign -configuration Release \
    -sdk iphonesimulator -showBuildSettings COSIGN_ENABLE_SUPPORT_TICKETS=YES 2>/dev/null)
assert_setting COSIGN_ENABLE_SUPPORT_TICKETS YES "$release_opt_in_settings"
assert_setting COSIGN_ENABLE_IOS_WORKSPACES NO "$release_opt_in_settings"

preview_settings=$(xcodebuild \
    -project "$project_file" -target Cosign -configuration Preview \
    -sdk iphonesimulator -showBuildSettings 2>/dev/null)
assert_setting COSIGN_ENABLE_SUPPORT_TICKETS NO "$preview_settings"
assert_setting COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW NO "$preview_settings"

printf '%s\n' 'Support Release defaults to NO; CLI opt-in resolves to YES with Production workspaces still NO; Preview remains independently gated.'
