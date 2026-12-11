#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-deliverables.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/DealDeliverablesView.swift"
service_source="$repo_root/ios/Cosign/Sources/DealDeliverablesService.swift"
attempt_store="$repo_root/ios/Cosign/Sources/DealDeliverableAttemptStore.swift"
policy_source="$test_dir/DealDeliverablePolicy.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source" "$service_source" "$attempt_store"

python3 - "$view_source" "$service_source" "$attempt_store" "$policy_source" <<'PY'
from pathlib import Path
import sys

view_path, service_path, store_path, policy_path = map(Path, sys.argv[1:])
view = view_path.read_text()
service = service_path.read_text()
store = store_path.read_text()

for text in (
    "contextGeneration += 1",
    "busyID = nil",
    "responseBelongsToCurrentView(",
    "generation: operationContext, dealID: operationDealID, session: operationSession",
    "currentSessionUserID: activeSessionUserID",
    '"Submission status is still unclear."',
    '"Submission saved. You can safely check it again."',
    "reviewSavedMessage(pendingReview?.action ?? .begin)",
    '"Discard the saved link request?"',
    'Button("Try again")',
    ".accessibilityAddTraits(.updatesFrequently)",
    '"Checks the saved request without creating another submission"',
    '". Retry uses the same link."',
    '"Retry link submission"',
    '"Retry saved review"',
    'case .notStarted: "Submit for review"',
    'case .revisionRequested: "Resubmit for review"',
    '"Replace submission"',
    'isExpanded: instructionsExpansionBinding(for: item, isNext: isActiveStep)',
    'instructionsExpansionOverrides = [:]',
    'loadingState("Loading deliverables")',
    'title: "Deliverables couldn’t load"',
    'detail: "Try again to check the latest saved links and review status."',
    'role == .creator ? "No deliverable links" : "No deliverables to review"',
    '"Check the brief for the agreed way to submit your work."',
    'guard role == .creator else { return "There are no links to review." }',
    'Text(activeStepLabel(for: item))',
    'return item.state == .revisionRequested ? "Resubmit next" : "Submit next"',
    'return item.state == .inReview ? "Decision needed" : "Review next"',
    'withBrandReviewCount: withBrandReview',
    'Text("Waiting for Creator links")',
    '.task {\n            guard Self.isEnabled(for: role) else { return }\n            await watchAuthChanges()\n        }',
    'for await _ in client.auth.authStateChanges',
    '.task(id: realtimeTaskKey)',
    'await refreshWhileActive()',
    'role == .creator',
    'onStageChange: ((CosignDealStage) -> Void)?',
    'if latestStage != dealStage { onStageChange?(latestStage) }',
    'InAppNotificationRealtimeContract.topic(for: ownerID)',
    'event: InAppNotificationRealtimeContract.event',
    'try await channel.subscribeWithError()',
    'scheduleRealtimeRefresh()',
    'await flushPendingRealtimeRefresh()',
    'realtimeConnectionGeneration += 1',
    'DealDeliverablesRealtimeRefreshPolicy.shouldRecoverUnsubscribedChannel(',
    '.realtimeReconnectGraceNanoseconds',
    'title: "Sign in to view this deal"',
    'guard request == refreshGeneration, context == contextGeneration else { return }',
    'else if standalone {\n                ScrollView {\n                    unavailableStandaloneState',
    'private var unavailableStandaloneState: some View',
    'current.state == item.state, workflowIsOpen(current)',
    'private func submissionBinding(for item: DealDeliverable)',
    'scheduleDraftSave(value, deliverableID: item.deliverable_id)',
    'restoreDraftsIfNeeded(',
    'DealDeliverableDraftStore.load(',
    'DealDeliverableDraftStore.save(',
    'flushDrafts()',
    'Text("Draft saved on this device")',
    'The link is back in your draft; refresh before resubmitting.',
    'DealDeliverablesService.submit(\n                attempt, expectedUserID: operationUserID',
    'DealDeliverablesService.performReview(\n                attempt, expectedUserID: operationUserID',
):
    assert text in view, f"Missing deliverable UI/recovery contract: {text}"

recovery_start = view.index(
    'guard case .unsubscribed = status, hasSubscribed else { continue }',
    view.index('@MainActor private func refreshWhileActive()')
)
recovery_end = view.index('await client.removeChannel(channel)', recovery_start)
recovery = view[recovery_start:recovery_end]
assert recovery.index('Task.sleep(') < recovery.index(
    'DealDeliverablesRealtimeRefreshPolicy.shouldRecoverUnsubscribedChannel('
), "replace an unsubscribed channel only after the socket reconnect grace"
assert recovery.index(
    'DealDeliverablesRealtimeRefreshPolicy.shouldRecoverUnsubscribedChannel('
) < recovery.index('currentSessionIdentity == listenerSession'), \
    "recover only after checking the active listener and authenticated account"
assert '''guard Self.isEnabled(for: role) else { return }
            await refreshWhileActive()''' in view, \
    "Creator and Brand deliverables must both start the private listener"
assert 'CosignBackend.privateRealtimeClient(expectedOwnerID: ownerID)' in view, \
    "The deliverables listener must own its channel separately from the badge and Inbox"
assert '''guard role == .brand else { return }
                    while await waitForRealtimeRetry()''' in view, \
    "Brand must recheck permission while the review remains open"
assert 'if hideDeliverablesAfterAccessDenial(error) { return }' in view, \
    "Confirmed access denial must clear private state before offering a retry"

for text in (
    "current.current_version == item.current_version",
    "current.state == item.state, workflowIsOpen(current)",
    "workflowIsOpen(item), canSubmit(item.state)",
    "expectedVersion = reviewedVersion",
    "DealDeliverableAttemptStore.save(attempt, userID: userID)",
    "DealDeliverableReviewAttemptStore.save(attempt, userID: userID)",
    '"submit_deal_deliverable_link"',
    '"begin_deal_deliverable_review"',
    '"request_deal_deliverable_revision"',
    '"approve_deal_deliverable"',
    "p_expected_version: attempt.expectedVersion",
    "p_request_id: attempt.requestID",
):
    assert text in view + service, f"Missing eligibility/version/idempotency contract: {text}"

for text in (
    'return "\\(withBrandReviewCount) with the Brand for review"',
    'if approvedCount >= totalCount { return "All deliverables approved" }',
):
    assert text in service, f"Missing truthful Creator progress summary: {text}"

for text in (
    "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly",
    "DealDeliverableWorkflowPolicy.isValidSubmissionAttempt(attempt)",
    "DealDeliverableWorkflowPolicy.isValidReviewAttempt(attempt)",
    "saved != attempt",
):
    assert text in store, f"Missing device-only retry-store contract: {text}"

for marker in (
    "static func clear(\n        _ attempt: DealDeliverableReviewAttempt, userID: UUID",
    "static func clear(\n        _ attempt: DealDeliverableSubmissionAttempt, userID: UUID",
):
    clear_start = store.index(marker)
    clear_end = store.index("\n    static func discardUnrecoverable", clear_start)
    clear_method = store[clear_start:clear_end]
    assert clear_method.index("load(userID: userID, dealID: attempt.dealID)") < \
        clear_method.index("mayDelete(saved: saved, matching: attempt)") < \
        clear_method.index("SecItemDelete("), \
        "A review/submission result may clear only its exact saved attempt."
assert "DealDeliverableReviewAttemptStore.clear(userID:" not in view and \
       "DealDeliverableAttemptStore.clear(userID:" not in view, \
    "UI cleanup must pass the exact completed/rejected attempt, never only a stale deal key."
assert "DealDeliverableReviewAttemptStore.clear(attempt, userID: operationUserID)" in view
assert "DealDeliverableAttemptStore.clear(attempt, userID: userID)" in view

for text in (
    'private static let service = "com.cosign.deal-deliverable-draft"',
    'DealDeliverableDraftPolicy.scope(',
    'DealDeliverableDraftPolicy.isValid(draft)',
    'static func clear(',
):
    assert text in store, f"Missing secure deliverable-draft contract: {text}"

attempt_save = view.index("DealDeliverableAttemptStore.save(attempt, userID: userID)")
network_submit = view.index(
    "DealDeliverablesService.submit(\n                attempt, expectedUserID: operationUserID"
)
assert attempt_save < network_submit, "the exact submission retry must be secured before sending"
list_result = view.index(
    "let latestItems = try await DealDeliverablesService.list(\n                dealID: dealID, expectedUserID: actorID"
)
restore_drafts = view.index("restoreDraftsIfNeeded(", list_result)
apply_result = view.index("items = latestItems", restore_drafts)
assert list_result < restore_drafts < apply_result, "draft restore must precede an editable loaded screen"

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
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

retry_start = view.index('Button("Try again")')
retry_end = view.index('.contentShape(Rectangle())', retry_start) + len('.contentShape(Rectangle())')
post_link_retry = view[retry_start:retry_end]
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in post_link_retry and \
    '.contentShape(Rectangle())' in post_link_retry, \
    "Brand post-link retry must have a full-width 44pt hit target."
heading = declaration(view, '@ViewBuilder private func deliverableHeading(')
assert 'if dynamicTypeSize.isAccessibilitySize' in heading and \
       heading.count('Text(stateLabel(item))') == 2 and \
       heading.count('Text(activeStepLabel(for: item))') == 2 and \
       heading.count('Text("v\\(item.current_version)")') == 2 and \
       'VStack(alignment: .leading, spacing: 4)' in heading and \
       'HStack(spacing: 7)' in heading and \
       'Spacer(minLength: 4)' in heading and \
       '.accessibilityElement(children: .combine)' in heading, \
    "Deliverable status, active-step, and version metadata must stack at accessibility sizes while retaining the compact combined row."
item_card = declaration(view, "private func itemCard(_ item: DealDeliverable) -> some View {")
assert '.frame(width: dynamicTypeSize.isAccessibilitySize ? 44 : 28, alignment: .leading)' in item_card, \
    "Deliverable sequence numbers must have a wider slot at accessibility text sizes."
history = declaration(view, 'private func history(_ item: DealDeliverable) -> some View {')
assert 'if dynamicTypeSize.isAccessibilitySize' in history and \
    history.count('historySubmissionLink(submission)') == 2 and \
    'Text(submittedAt).font(.caption2).foregroundStyle(muted)' in history, \
    "Version history must stack its link and date at accessibility sizes while preserving compact rows."
version_link = declaration(view, 'private func historySubmissionLink(_ submission: DealDeliverableSubmission)')
assert '.frame(minHeight: 44, alignment: .leading)' in version_link and \
    '.contentShape(Rectangle())' in version_link, \
    "Saved deliverable version links must keep a 44pt hit area."

brand_post_section = declaration(view, 'private var brandCreatorPostLinksSection: some View {')
assert 'if dynamicTypeSize.isAccessibilitySize' in brand_post_section and \
    'creatorPostLinkDetails(link, url: url)' in brand_post_section and \
    'creatorPostTimingStatus(link)' in brand_post_section and \
    'HStack(alignment: .top, spacing: 12)' in brand_post_section and \
    'VStack(alignment: .leading, spacing: 8)' in brand_post_section, \
    "Verified-post metadata and status must stack at accessibility sizes while retaining the standard row."
brand_post_link = declaration(view, 'private func creatorPostLinkDetails(')
assert 'Link("Open verified \\(link.platformName) post", destination: url)' in brand_post_link and \
    'minHeight: 44' in brand_post_link and \
    '.contentShape(Rectangle())' in brand_post_link, \
    "Verified-post links must preserve their destination and provide a 44pt rectangular hit target."

unavailable_state = declaration(view, "private var unavailableStandaloneState:")
for text in (
    'title: "Deliverables are unavailable"',
    'This section isn’t available in this version of the app.',
    'symbol: "lock"',
):
    assert text in unavailable_state, f"Missing truthful disabled-route state: {text}"
for action in ('Button(', 'Link(', 'NavigationLink('):
    assert action not in unavailable_state, \
        f"Disabled standalone deliverables must not expose an action: {action}"

review_method = declaration(view, "@MainActor private func review(")
for text in (
    "guard !loading, !failed, workflowIsOpen(item)",
    "current.current_version == item.current_version",
    "current.reviewed_version == item.reviewed_version",
    "current.state == item.state, workflowIsOpen(current)",
    "action == .begin ? canReview(current.state) : current.state == .inReview",
):
    assert text in review_method, f"Stale review action must be rejected unless {text}"

review_dispatch = review_method.index("let result = try await DealDeliverablesService.performReview(")
review_preflight = review_method[:review_dispatch]
assert review_preflight.index("if retry {") < review_preflight.index("try await DealDeliverablesService.hasReviewReceipt(")
assert review_preflight.index("guard pendingReview == attempt") < review_preflight.index("if confirmed {")
assert review_preflight.index("finalizeConfirmedReview(attempt, userID: operationUserID)") < \
    review_preflight.index("await refresh()", review_preflight.index("if confirmed {"))
assert "await refresh()\n                    return" in review_preflight, \
    "A confirmed saved review must return before dispatching the review mutation again."
assert "if hideDeliverablesAfterAccessDenial(error) { return }" in review_preflight
review_receipt = declaration(service, "static func hasReviewReceipt(")
assert '"has_my_deal_deliverable_review_receipt"' in review_receipt
assert "performReview(" not in review_receipt and "mutate(" not in review_receipt
assert "expectedUserID: expectedUserID, expectedSession: expectedSession" in review_receipt
assert "p_operation: attempt.action.receiptOperation, p_feedback: attempt.feedback" in review_receipt
assert 'error.code == "PGRST202"' in review_receipt
refresh_review = declaration(view, "@MainActor private func refresh()")
assert refresh_review.index("try await DealDeliverablesService.hasReviewReceipt(") < \
    refresh_review.index("finalizeConfirmedReview(savedReview, userID: actorID)") < \
    refresh_review.index("DealDeliverablesService.list("), \
    "Restoring a saved review should recover its receipt independently from a full history load."
assert "if confirmed, pendingReview == savedReview" in refresh_review

mutation_method = declaration(service, "private static func mutate<Parameters: Encodable>(")
transport = declaration(service, "private static func execute<Result: Decodable, Parameters: Encodable>(")
assert "expectedUserID: expectedUserID, expectedSession: expectedSession" in mutation_method
session_capture = transport.index("let session = try await authClient.auth.session")
first_check = transport.index("        try verifySession()", session_capture)
client_creation = transport.index("CosignBackend.client(accessToken: session.accessToken)")
dispatch_check = transport.index("        try verifySession()", client_creation)
rpc = transport.index("requestClient.rpc(function, params: params).execute().value")
error_check = transport.index("try verifySession()", transport.index("catch {", rpc))
success_check = transport.rindex("try verifySession()")
assert session_capture < first_check < client_creation < dispatch_check < rpc < error_check < success_check
assert "EmailAuthService.recoveryIdentity(session) == expectedSession" in transport and \
       "active.map(EmailAuthService.recoveryIdentity) == expectedSession" in transport

history_apply = declaration(view, "@MainActor private func applySuccessfulHistoryRead(")
assert "items = latestItems" in history_apply and "failed = false" in history_apply, \
    "A successful history read must clear any earlier refresh-failure state"
assert review_method.count("applySuccessfulHistoryRead(") == 3, \
    "All successful review-history reload paths must clear stale refresh-failure state"
review_success = review_method[
    review_method.index(
        "let result = try await DealDeliverablesService.performReview(\n                attempt, expectedUserID: operationUserID"
    ): 
    review_method.index("        } catch let error as DealDeliverablesError")
]
review_history_read = review_success.index(
    "let latestItems = try await DealDeliverablesService.list(\n                    dealID: operationDealID, expectedUserID: operationUserID"
)
review_history_match = review_success.index(
    "if DealDeliverablesService.confirms(attempt, in: latestItems)"
)
review_finalize = review_success.index("finalizeConfirmedReview(attempt, userID: operationUserID)")
assert review_history_read < review_history_match < review_finalize, \
    "review cleanup must wait for exact review-history confirmation"
assert "DealDeliverableReviewAttemptStore.clear(" not in review_success[:review_history_match], \
    "a successful RPC must not discard its idempotency key before history confirms it"
assert review_success.count("pendingReview = attempt") == 2, \
    "lagging and unavailable review history must retain the exact saved attempt"
assert 'Review saved. History is still updating; check the saved review to retry safely.' \
    in review_success, "lagging review history must offer a safe same-request retry"
assert 'Review saved. History couldn’t refresh; retrying will check the same review safely.' \
    in review_success, "failed review history must retain an explicit safe retry"

submit_method = declaration(view, "@MainActor private func submit(")
assert submit_method.count("applySuccessfulHistoryRead(") == 1, \
    "The accepted mutation's successful history read must clear stale refresh-failure state"
retry_attempt = submit_method[submit_method.index("if retry {"):submit_method.index("        } else {", submit_method.index("if retry {"))]
assert "guard !loading, let pending, pending.deliverableID == item.deliverable_id" in retry_attempt and \
       "attempt = pending" in retry_attempt and "requestID: UUID()" not in retry_attempt, \
    "an explicit retry must reuse the exact device-saved request and immutable link"
assert submit_method.index("if submissionConfirmed {") < \
       submit_method.index("await refresh()", submit_method.index("if submissionConfirmed {")) < \
       submit_method.index("let confirmed = try await DealDeliverablesService.hasSubmissionReceipt(") < \
       submit_method.index("DealDeliverablesService.submit(\n                attempt, expectedUserID: operationUserID"), \
    "an already acknowledged submission refreshes instead of being submitted again"

retry_receipt_start = submit_method.index("let confirmed = try await DealDeliverablesService.hasSubmissionReceipt(")
mutation_start = submit_method.index(
    "_ = try await DealDeliverablesService.submit(\n                attempt, expectedUserID: operationUserID",
    retry_receipt_start,
)
retry_preflight = submit_method[retry_receipt_start:mutation_start]
assert "guard responseBelongsToCurrentView(" in retry_preflight and \
       "guard pending == attempt" in retry_preflight, \
    "a receipt response must still belong to the original deal, view, and signed-in actor"
confirmed_receipt_branch = retry_preflight[
    retry_preflight.index("if confirmed {"):retry_preflight.index("        } catch {")
]
assert confirmed_receipt_branch.index("finalizeConfirmedSubmission(") < \
       confirmed_receipt_branch.index("return"), \
    "a positive receipt finalizes and exits before another mutation"
assert "Couldn’t check the saved submission. Check again before sending another link." in retry_preflight and \
       "if hideDeliverablesAfterAccessDenial(error) { return }" in retry_preflight and \
       retry_preflight.rindex("return") > retry_preflight.index("catch {"), \
    "a transient receipt failure stops the retry, while access denial hides private state"
assert "clearSubmissionAttempt(" not in retry_preflight and \
       "DealDeliverableAttemptStore.clear(" not in retry_preflight, \
    "receipt errors and stale context must retain the private saved retry"

receipt_read = declaration(service, "static func hasSubmissionReceipt(")
assert '"has_my_deal_deliverable_submission_receipt"' in receipt_read and \
       "p_deal_id: attempt.dealID" in receipt_read and \
       "p_deliverable_id: attempt.deliverableID" in receipt_read and \
       "p_expected_version: attempt.expectedVersion" in receipt_read and \
       "p_request_id: attempt.requestID" in receipt_read and \
       "p_url: attempt.url" in receipt_read, \
    "receipt lookup must bind the exact saved request inputs and remain read-only"
assert "static func submit(" not in receipt_read and "mutate(" not in receipt_read
assert "expectedUserID: expectedUserID, expectedSession: expectedSession" in receipt_read
assert 'error.code == "PGRST202"' in receipt_read and "return false" in receipt_read[receipt_read.index("catch let error"):], \
    "an older backend with no receipt RPC must fall through to the exact idempotent mutation"

refresh_method = declaration(view, "@MainActor private func refresh()")
assert refresh_method.index("DealDeliverableAttemptStore.load(") < \
       refresh_method.index("DealDeliverablesService.hasSubmissionReceipt(") < \
       refresh_method.index("DealDeliverablesService.list(") < \
       refresh_method.index("restoreDraftsIfNeeded(") < \
       refresh_method.index("items = latestItems"), \
    "reopen must check the saved receipt before loading history and restoring drafts"
assert "if confirmed, pending == savedSubmission" in refresh_method and \
       "finalizeConfirmedSubmission(" in refresh_method, \
    "a receipt found on reopen must finalize only the still-matching private attempt"
assert "DealDeliverablesService.confirms(\n                pending, in: latestItems, acknowledgedMutation: submissionConfirmed" \
       in refresh_method, \
    "history remains the fallback when an older backend lacks the receipt RPC"
assert "try await DealDeliverablesService.hasSubmissionReceipt(" in refresh_method and \
       refresh_method.index("guard request == refreshGeneration, context == contextGeneration") < \
       refresh_method.index("finalizeConfirmedSubmission(") < \
       refresh_method.index("DealDeliverablesService.list("), \
    "stale refresh responses cannot apply a receipt to a changed deal or account"

success_start = submit_method.index(
    "do {\n            _ = try await DealDeliverablesService.submit(\n                attempt, expectedUserID: operationUserID"
)
success_end = submit_method.index("        } catch let error", success_start)
confirmed_submit_path = submit_method[success_start:success_end]
confirmed_rpc = confirmed_submit_path.index("DealDeliverablesService.submit(")
owner_guard = confirmed_submit_path.index("guard responseBelongsToCurrentView(", confirmed_rpc)
submission_analytics = confirmed_submit_path.index("ProductAnalyticsService.record(", owner_guard)
assert confirmed_rpc < owner_guard < submission_analytics, \
    "Creator submission analytics must wait until the initiating account is still current"
assert "eventID: attempt.requestID" in confirmed_submit_path[submission_analytics:]
assert "expectedActorID: operationUserID" in confirmed_submit_path[submission_analytics:], \
    "A queued submission event must remain bound to the Creator who submitted it"
assert confirmed_submit_path.count(".deliverableSubmitted") == 1, \
    "A confirmed submission should queue one consent-gated analytics event"
history_read = confirmed_submit_path.index(
    "let latestItems = try await DealDeliverablesService.list(\n                    dealID: operationDealID, expectedUserID: operationUserID"
)
history_match = confirmed_submit_path.index("DealDeliverablesService.confirms(")
finalize_confirmed = confirmed_submit_path.index("finalizeConfirmedSubmission(")
assert history_read < history_match < finalize_confirmed, \
    "submission cleanup must wait for the authorized current projection and exact confirmation"
assert "acknowledgedMutation: true" in confirmed_submit_path[history_match:finalize_confirmed]
for text in (
    "pending = attempt",
    "submissionConfirmed = true",
    "Link saved. History is still updating. Check the saved submission to refresh it.",
    "Link saved. History couldn’t refresh. Check the saved submission again.",
):
    assert text in confirmed_submit_path, \
        f"an accepted RPC with lagging/unavailable history must retain the exact retry: {text}"

ambiguous_start = submit_method.index("        } catch {", submit_method.index(
    "} catch let error as DealDeliverablesError where error == .invalidInput"
))
ambiguous_end = submit_method.index("\n        }\n        if responseBelongsToCurrentView(", ambiguous_start)
ambiguous_path = submit_method[ambiguous_start:ambiguous_end]
uncertain = ambiguous_path[ambiguous_path.index("            } else {"):]
assert "pending = attempt" in uncertain and \
       '"The result is uncertain. Check the saved submission before trying again."' in uncertain and \
       "await refresh()" in uncertain and "return" in uncertain, \
    "an ambiguous mutation result must retain the exact retry and resolve through receipt-first refresh"
assert "clearSubmissionAttempt(" not in uncertain, \
    "an ambiguous mutation outcome cannot erase its idempotency key"

access_clear = declaration(view, "@MainActor private func clearAccessScopedState()")
hide_access = declaration(view, "@MainActor private func hideDeliverablesAfterAccessDenial(")
assert "DealDeliverableAttemptStore.clear(" not in access_clear and \
       "DealDeliverableAttemptStore.discardUnrecoverable(" not in access_clear and \
       "DealDeliverableAttemptStore.clear(" not in hide_access, \
    "access denial clears screen state while retaining the device-private retry for its owner"
for reset in ("contextGeneration += 1", "items = []", "brandCreatorPostLinks = []", "drafts = [:]",
              "pending = nil", "pendingReview = nil", "loadedUserID = nil", "loadedDealID = nil", "loadedSession = nil", "userID = nil"):
    assert reset in access_clear, f"Changing the owner must invalidate {reset}"
assert "var expectedOwnerID: UUID? = nil" in view
session_scope = declaration(view, "private var currentSessionIdentity:")
assert "EmailAuthService.activeRecoveryIdentity" in session_scope and \
       "session.sessionID != nil" in session_scope and \
       "ownerForRoute(session.ownerID, expected: expectedOwnerID)" in session_scope
unavailable_scope = declaration(view, "private var notificationOwnerUnavailable:")
assert "expectedOwnerID != nil && currentSessionUserID == nil" in unavailable_scope
body = declaration(view, "var body: some View")
assert body.index("if notificationOwnerUnavailable") < body.index("signInRequiredState") < body.index("else if Self.isEnabled(for: role)")
assert "loadedSession != currentSessionIdentity" in body
blocked = refresh_review[refresh_review.index("guard let requestSession = currentSessionIdentity"):refresh_review.index("if loadedDealID != dealID")]
assert "clearAccessScopedState()" in blocked and "sessionUnavailable = true" in blocked and "return" in blocked
assert refresh_review.index("let actorID = requestSession.ownerID") < refresh_review.index("DealDeliverableAttemptStore.load(")
history_read = refresh_review.index("let latestItems = try await DealDeliverablesService.list(")
assert history_read < refresh_review.index("!Task.isCancelled, currentSessionIdentity == requestSession else { return }", history_read) < \
       refresh_review.index("restoreDraftsIfNeeded(") < refresh_review.index("items = latestItems") < \
       refresh_review.index("loadedSession = requestSession")
view_response = declaration(view, "private func responseBelongsToCurrentView(")
assert "loadedSession == session, currentSessionIdentity == session" in view_response
assert "currentSessionUserID: activeSessionUserID" in view_response
for action in (submit_method, review_method):
    assert action.index("expectedContext == contextGeneration") < action.index("operationSession = loadedSession")
    assert action.count("responseBelongsToCurrentView(") == action.count(
        "generation: operationContext, dealID: operationDealID, session: operationSession"
    )
    assert "expectedSession: operationSession" in action
for control in (item_card, declaration(view, "private func approveButton("),
                declaration(view, "private func revisionButton(")):
    assert "let actionContext = contextGeneration" in control
    assert "expectedContext: actionContext" in control
for binding in ("private func binding(", "private func submissionBinding("):
    assert "inputContext == contextGeneration" in declaration(view, binding)
brand_post_read = declaration(view, "@MainActor private func loadBrandCreatorPostLinks(")
assert brand_post_read.index("isCurrentOwnerContext(expectedUserID)") < \
       brand_post_read.index("BrandDealCreatorPostLinksService.list(") < \
       brand_post_read.rindex("isCurrentOwnerContext(expectedUserID)", 0, brand_post_read.index("brandCreatorPostLinks = links"))

watch_owner = declaration(view, "@MainActor private func watchAuthChanges()")
assert watch_owner.index("observed != nextSession || loadedSessionChanged") < \
       watch_owner.index("refreshGeneration += 1") < watch_owner.index("clearAccessScopedState()") < \
       watch_owner.index("realtimeConnectionGeneration += 1")
realtime_scope = declaration(view, "@MainActor private func refreshWhileActive()")
assert realtime_scope.index("guard !notificationOwnerUnavailable") < realtime_scope.index("await refresh()")
assert realtime_scope.index("while !notificationOwnerUnavailable") < realtime_scope.index("let authenticated = try await authClient.auth.session")
assert realtime_scope.index("EmailAuthService.recoveryIdentity(authenticated) == listenerSession") < \
       realtime_scope.index("currentSessionIdentity == listenerSession") < \
       realtime_scope.index("CosignBackend.privateRealtimeClient(expectedOwnerID: ownerID)")
event_scope = realtime_scope[realtime_scope.index("for await _ in updates"):]
assert event_scope.index("realtimeListenerID == listenerID") < \
       event_scope.index("currentSessionIdentity == listenerSession") < event_scope.index("scheduleRealtimeRefresh()")
assert 'expectedOwnerID?.uuidString ?? "current"' in declaration(view, "private var realtimeTaskKey:")

list_method = declaration(service, "static func list(")
assert list_method.index('"list_deal_deliverables"') < \
       list_method.index("expectedSession: expectedSession") < list_method.index("return rows")

for filename, direct_route in (
    ("CreatorDealWorkspaceView.swift", "dealID: workspace.deal_id,\n            role: .creator,\n            expectedOwnerID: expectedOwnerID,\n            dealStage:"),
    ("BrandContractsView.swift", "dealID: card.deal_id, role: .brand, standalone: true,\n                                        dealStage:"),
    ("DealConversationView.swift", "DealDeliverablesView(dealID: dealID, role: role, standalone: true)"),
):
    assert direct_route in (view_path.parent / filename).read_text(), f"Direct deliverables path changed in {filename}"

ready_panel = declaration(view, "private var readyPanelSession:")
assert "!loading" in ready_panel and "isCurrentOwnerContext(loadedSession.ownerID)" in ready_panel
assert "guard !Task.isCancelled, readyPanelSession == session else { return }" in view
creator_workroom = (view_path.parent / "CreatorDealWorkspaceView.swift").read_text()
assert "!(initialSection == .deliverables && deliverablesReady)" in creator_workroom
assert "onPanelReady: {\n                guard initialSection == .deliverables else { return }" in creator_workroom

finalize_method = declaration(view, "@MainActor private func finalizeConfirmedSubmission(")
assert finalize_method.index("guard savedAttempt == attempt") < \
       finalize_method.index("DealDeliverableDraftStore.clearSubmittedLink(") < \
       finalize_method.index("clearSubmissionAttempt("), \
    "keep the idempotency key until the saved device draft is cleared too"
assert "if draft == nil || DealDeliverableDraftPolicy.matchesSubmittedLink(draft, submittedURL: attempt.url)" \
       in finalize_method, \
    "confirmation may clear only the submitted draft value, preserving a newer edit"
for text in (
    "DealDeliverableDraftPolicy.matchesSubmittedLink(draft, submittedURL: attempt.url)",
    "drafts[deliverableID] = retainedDraft",
    "pending = attempt",
    'this device couldn’t clear the old draft. Check the saved submission again.',
):
    assert text in finalize_method, \
        f"a failed device-draft cleanup must retain the safe retry: {text}"

draft_restore = declaration(view, "@MainActor private func restoreDraftsIfNeeded(")
assert "pending" not in draft_restore and "for item in latestItems" in draft_restore, \
    "restore authorized drafts for each deliverable even when a submission is pending"
draft_binding = declaration(view, "private func submissionBinding(")
assert "DealDeliverableDraftPolicy.displayedLink(" in draft_binding and "guard pending == nil" in draft_binding, \
    "the retry field uses the immutable link while other stored input stays separate"
draft_clear = declaration(store, "static func clearSubmittedLink(")
assert draft_clear.index("try load(") < draft_clear.index("matchesSubmittedLink(") < draft_clear.index("try clear("), \
    "check the target's current stored link before deleting it"
submit = declaration(view, "@MainActor private func submit(")
assert submit.index("flushDrafts()") < submit.index("DealDeliverableAttemptStore.save("), \
    "persist edits whose debounce has not run before starting a recoverable submission"
discard = declaration(view, "@MainActor private func discardSavedRetry(")
assert "drafts[discardedAttempt.deliverableID]?.isEmpty != false" in discard and \
       discard.index("if savedDraft == nil") < discard.index("DealDeliverableDraftStore.save("), \
    "discarding a retry must preserve a separate draft"

review_finalize_method = declaration(view, "@MainActor private func finalizeConfirmedReview(")
assert review_finalize_method.index("DealDeliverableReviewAttemptStore.clear(") < \
    review_finalize_method.index("pendingReview = nil"), \
    "keep the review idempotency key when local cleanup fails"
assert "pendingReview = attempt" in review_finalize_method, \
    "a failed review-attempt cleanup must retain its exact retry"

review_action = declaration(store, "enum DealDeliverableReviewAction:")
review_attempt = declaration(store, "struct DealDeliverableReviewAttempt:")
clear_policy = declaration(store, "enum DealDeliverableAttemptClearPolicy {")
policy_start = service.index("enum DealDeliverableActorRole:")
policy_end = service.index("private struct ListDealDeliverablesParameters:")
plan_source = service_path.with_name("BrandContractsService.swift").read_text()
notification_source = service_path.with_name("InAppNotificationsService.swift").read_text()
plan_dates = "enum BrandContractInstallmentPlanRules {\n" + "\n".join((
    declaration(plan_source, "static func parseDate("),
    declaration(plan_source, "private static func dateFormatter("),
)) + "\n}\n"
policy_path.write_text(
    "import Foundation\n\n"
    + plan_dates + "\n"
    + review_action + "\n\n"
    + review_attempt + "\n\n"
    + clear_policy + "\n\n"
    + declaration(notification_source, "enum CosignNotificationEvent:") + "\n\n"
    + declaration(notification_source, "struct CreatorDeliverableNoticeTarget:") + "\n\n"
    + service[policy_start:policy_end]
)
print("Deal deliverable UI and server-contract checks passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift" \
    "$policy_source" \
    "$repo_root/ios/tests/deal-deliverables/DealDeliverablePolicyTests.swift" \
    -o "$test_dir/deal-deliverable-policy-tests"
TZ=Pacific/Kiritimati "$test_dir/deal-deliverable-policy-tests"
sh "$repo_root/ios/tests/creator-deliverable-review-notice/run.sh"
sh "$repo_root/ios/tests/deal-deliverables/run-session.sh"
