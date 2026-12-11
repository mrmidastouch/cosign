#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-payment-status.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

billing_source="$repo_root/ios/Cosign/Sources/BrandBillingView.swift"
status_source="$repo_root/ios/Cosign/Sources/DealPaymentStatusView.swift"
service_source="$repo_root/ios/Cosign/Sources/DealPaymentsService.swift"
creator_deals_source="$repo_root/ios/Cosign/Sources/CreatorDealsView.swift"
brand_contract_service_source="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"
brand_contract_view_source="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
stripe_adapter_source="$repo_root/ios/Cosign/Sources/StripeTestPaymentSheetAdapter.swift"
live_checkout_source="$repo_root/ios/Cosign/Sources/StripeLiveCheckout.swift"
completion_source="$repo_root/ios/Cosign/Sources/DealCompletionDisputeViews.swift"
project_source="$repo_root/ios/Cosign.xcodeproj/project.pbxproj"
model_source="$test_dir/DealPaymentModels.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$billing_source" "$status_source" "$service_source" "$creator_deals_source" \
    "$brand_contract_service_source" "$brand_contract_view_source" "$stripe_adapter_source" "$completion_source" "$live_checkout_source"

python3 - "$billing_source" "$status_source" "$service_source" "$creator_deals_source" \
    "$brand_contract_service_source" "$brand_contract_view_source" "$stripe_adapter_source" "$project_source" "$model_source" "$completion_source" "$live_checkout_source" <<'PY'
from pathlib import Path
import sys

(
    billing_path, status_path, service_path, creator_deals_path,
    brand_contract_service_path, brand_contract_view_path, adapter_path, project_path, model_path, completion_path, live_checkout_path,
) = map(Path, sys.argv[1:])
billing = billing_path.read_text()
status = status_path.read_text()
service = service_path.read_text()
creator_deals = creator_deals_path.read_text()
brand_contract_service = brand_contract_service_path.read_text()
brand_contract_view = brand_contract_view_path.read_text()
adapter = adapter_path.read_text()
live_checkout = live_checkout_path.read_text()
project = project_path.read_text()
ios_dir = project_path.parent.parent
project_yml = (ios_dir / "project.yml").read_text()
info_plist = (ios_dir / "Cosign/Info.plist").read_text()

def block(source: str, marker: str) -> str:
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

receipt = block(status, "private func obligationStatus(")
assert "DealPaymentCycleObligationPolicy.matches($0, preflight: details)" in receipt
assert "let testAdjustment = currentCycle?.test_adjustment" in receipt
assert "DealPaymentTestAdjustmentCaption(adjustment: testAdjustment, currencyCode: currentCycle.currency_code)" in receipt
schedule = block(status, "private var paymentScheduleSection:")
records = block(status, "private func recordedTerms(")
assert "cycle.statusTitle" in schedule and "cycle.statusTitle" in records
assert "DealPaymentTestAdjustmentCaption(adjustment: adjustment, currencyCode: cycle.currency_code)" in schedule
assert "DealPaymentTestAdjustmentCaption(adjustment: adjustment, currencyCode: cycle.currency_code)" in records

for text in (
    'status: "Not offered"',
    'Cosign does not offer subscription plans.',
    'Each signed contract sets a supported flat fee or installment schedule.',
    'Commission terms may be recorded in the agreement, but Cosign doesn’t calculate or pay commissions.',
    'title: "Live payments"',
    'status: "Off"',
    'title: "Staging test checkout"',
    'stripeTestPaymentCollectionPreviewEnabled',
    'Stripe Test checkout is available only from an eligible signed deal after required verification.',
    'Live payments remain off.',
    'Live payment collection and payouts remain off.',
    'Older reports are kept for the deal record. They don’t confirm receipt and can’t be newly submitted.',
):
    assert text in billing, f"Missing truthful billing copy: {text}"

for text in (
    'case .notReceived: "No receipt confirmed"',
    'Historical report: the Brand reported a transfer before Cosign checkout was available. Receipt isn’t verified.',
    'Historical transfer report withdrawn. No Cosign payment receipt is verified.',
    'This status comes from verified payment-provider records.',
    'signed_contract_required',
    'Text("Completion & payment")',
    'Text("Payment receipt")',
    'Awaiting Brand approval',
    'Completion submitted',
    'No payment receipt is confirmed. The Brand can use Staging test checkout for this signed obligation; no live funds move.',
    'The signed obligation is ready for Staging test checkout. Use a Stripe test card; no live funds move.',
    'The signed obligation is ready for the Brand’s Staging test checkout. No live funds move.',
    'The signed contract obligation is recorded. Cosign checkout isn’t available yet; don’t arrange payment outside Cosign.',
    'Payment receipt status is unavailable.',
    'Payment actions are paused while this deal is under review.',
    'Submit completion for review',
    'completionFailureMessage(',
    'Finish and get approval on every required deliverable below, then retry the saved completion request.',
    'The current contract must be signed before completion can be submitted.',
    'Approve completion',
    'static func paymentUnavailableMessage(code: String, message: String) -> String?',
    'cosign_payment_processing_not_live',
    'It does not move funds.',
    'Cosign checkout isn’t available yet. Don’t arrange payment outside Cosign.',
    'Retry payment status',
    'Showing the last loaded status.',
    'Retry same request',
    'DealPaymentStatusCopy.statusUpdate(details.status_at)',
    'Latest payment status update, \\(updatedAt)',
    '.accessibilityIdentifier("deal.payment.status-updated")',
    'deal.payment.phase',
    'deal.payment.attempt-status',
    'deal.payment.retry-action',
):
    assert text in status, f"Missing payment status/action contract: {text}"

payment_header = status[
    status.index('Text("Completion & payment")'):
    status.index('if loading && details == nil', status.index('Text("Completion & payment")'))
]
assert '.frame(' in payment_header and \
       'width: dynamicTypeSize.isAccessibilitySize ? 44 : 40' in payment_header and \
       'height: dynamicTypeSize.isAccessibilitySize ? 44 : 40' in payment_header and \
       '.accessibilityIdentifier("deal.payment.refresh")' in payment_header, \
    "Payment refresh must grow from the compact 40pt target to 44pt at accessibility text sizes."

sheet_completion = block(status, "@MainActor private func finishStripeTestPaymentSheet(")
assert all(f"case .{result}:" in sheet_completion for result in ("completed", "cancelled", "failed"))
assert sheet_completion.index("stripeTestPaymentSheetContext == context") < \
       sheet_completion.index("clearStripeTestReview()") < \
       sheet_completion.index("stripeTestVerificationContext = context"), \
    "All Stripe sheet outcomes must reconcile, and a stale sheet must leave the current review alone."
assert sheet_completion.index("isCurrentStripeTestAction(context)") < sheet_completion.index("clearStripeTestReview()")
verification = block(status, "@MainActor private func waitForStripeTestPaymentVerification(")
assert "stripeTestCheckoutAttempt == attempt" in verification and "await refresh()" in verification
assert verification.index("isCurrentStripeTestAction(context)") < verification.index("await refresh()")
assert "needsForegroundRefresh = true" in verification
assert "cycle_state" not in verification and "funding_status" not in verification, \
    "The generic installment projection cannot prove a Stripe Test receipt."
restore_checkout = block(status, "@MainActor private func restoreStripeTestCheckout(")
assert restore_checkout.index("StripeTestCheckoutAttemptStore.load(") < \
       restore_checkout.index("DealPaymentsService.stripeTestCheckoutStatus(") < \
       restore_checkout.index("refreshResultStillOwned(") < \
       restore_checkout.index("StripeTestCheckoutAttemptStore.clear(")
assert "if status == .unverified" in restore_checkout and "stripeTestCheckoutAttempt = attempt" in restore_checkout
assert restore_checkout.index("matchesCheckoutSession(session)") < restore_checkout.index("StripeTestCheckoutAttemptStore.load(")
assert restore_checkout.rindex("matchesCheckoutSession(session)", 0, restore_checkout.index("StripeTestCheckoutAttemptStore.clear(")) > \
       restore_checkout.index("DealPaymentsService.stripeTestCheckoutStatus(")
assert "restoreStripeTestCheckout(" in block(status, "@MainActor private func refresh()"), \
    "The normal payment route refresh must recover checkout after app relaunch."
checkout_store = block(status, "private enum StripeTestCheckoutAttemptStore")
assert "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in checkout_store
assert "SecItemUpdate" not in checkout_store and "guard saved == attempt else { throw" in checkout_store
assert "client_secret" not in checkout_store and "publishable_key" not in checkout_store
receipt_status = block(service, "static func stripeTestCheckoutStatus(")
assert all(name in receipt_status for name in (
    "stripeTestPaymentCollectionPreviewEnabled", "get_my_stripe_test_checkout_status",
    "p_deal_id: attempt.dealID", "p_obligation_id: attempt.obligationID", "p_quote_id: attempt.quoteID",
    "p_payment_intent_id: attempt.paymentIntentID", "ownerRequestContext(expectedOwnerID: expectedSession.ownerID)",
    "verifySession(context, expectedSession: expectedSession)",
))

verification_candidate = block(status, "private var brandVerificationCandidate:")
assert all(part in verification_candidate for part in (
    "role == .brand", "let workspaceID = brandWorkspaceID", "let ownerID = loadedUserID",
    "loadedDealID == dealID", "details.deal_id == dealID", "stripeTestCheckoutAttempt == nil",
    "!stripeTestCheckoutRecoveryBlocked", "BrandBillingScope(workspaceID: workspaceID, ownerID: ownerID)",
    "dealID: dealID, obligationID: obligationID, paymentVersion: paymentVersion", "generation: contextGeneration",
))
verification_context = block(status, "private func isCurrentBrandVerification(")
assert "!Task.isCancelled" in verification_context and "brandVerificationCandidate == handoff" in verification_context
assert "auth.currentSession?.user.id) == handoff.scope.ownerID" in verification_context
workspace_access = block(status, "private func hasBrandVerificationWorkspaceAccess(")
assert "workspaceID: handoff.scope.workspaceID, dealID: handoff.dealID" in workspace_access
assert "expectedActorID: handoff.scope.ownerID" in workspace_access
assert "card?.deal_id == handoff.dealID && isCurrentBrandVerification(handoff)" in workspace_access
verification_refresh = block(status, "private func refreshBrandVerificationBlock()")
assert verification_refresh.index("hasBrandVerificationWorkspaceAccess(handoff)") < \
       verification_refresh.index("DealPaymentsService.brandBusinessVerificationStatus(") < \
       verification_refresh.index("brandVerificationReadID == requestID", verification_refresh.index("DealPaymentsService.brandBusinessVerificationStatus(")) < \
       verification_refresh.index('if status.status == "verified"')
assert "workspaceID: handoff.scope.workspaceID, expectedOwnerID: handoff.scope.ownerID" in verification_refresh
assert "brandVerificationBlock = nil" in block(verification_refresh, 'if status.status == "verified"')
verification_open = block(status, "private func openBrandVerification(")
assert verification_open.index("hasBrandVerificationWorkspaceAccess(handoff)") < \
       verification_open.index("DealPaymentsService.preflight(") < \
       verification_open.index("handoff.matches(latest)") < \
       verification_open.index("presentedBrandVerification = handoff")
assert verification_open.count("isCurrentBrandVerification(handoff)") >= 2
assert "dealID: handoff.dealID, expectedOwnerID: handoff.scope.ownerID" in verification_open
verification_sheet = status[status.index(".sheet(item: $presentedBrandVerification"):
                            status.index(".task(id: stripeTestVerificationContext?.presentationID)")]
assert "if isCurrentBrandVerification(handoff)" in verification_sheet
assert "workspaceID: handoff.scope.workspaceID, expectedOwnerID: handoff.scope.ownerID" in verification_sheet
assert ".verificationPreview : .verificationStatus" in verification_sheet
assert "await refreshBrandVerificationBlock()" in verification_sheet
for mutation in ("collectStripeTestPayment(", "prepareStripeTestPaymentIntent(", "reviewStripeTestPayment(", "startBrandBusinessVerification(", "stripeTestPaymentSheetPresented = true"):
    assert mutation not in verification_open + verification_refresh + verification_sheet, \
        "A verification check or dismissal must not start checkout or a Persona inquiry."
for stale_state in ("brandVerificationBlock", "presentedBrandVerification", "brandVerificationReadID"):
    assert f"{stale_state} = nil" in block(status, "@MainActor private func clearPaymentContext()")
conversation = (ios_dir / "Cosign/Sources/DealConversationView.swift").read_text()
notices = (ios_dir / "Cosign/Sources/InAppNotificationsView.swift").read_text()
assert "brandWorkspaceID: role == .brand ? contractWorkspaceID : nil" in conversation
assert notices.count("role: .brand, stage:") >= 2 and notices.count("brandWorkspaceID: workspaceID") >= 2

due_date_label = block(status, "private func paymentDueDateLabel(_ value: String)")
assert "parser.timeZone = TimeZone(secondsFromGMT: 0)" in due_date_label and \
       "display.timeZone = TimeZone(secondsFromGMT: 0)" in due_date_label, \
    "Date-only payment deadlines must parse and display in UTC to avoid off-by-one dates."

assert '.task { await watchAuthChanges() }' in status, \
    "The payment panel must clear account-scoped state when the session changes."
assert "authenticatedOwnerMatches(requestedUserID)" in status, \
    "A saved retry must confirm its original actor is still signed in before the RPC."
stage_observer = block(status, '.onChange(of: stage)')
assert 'shouldRefreshAfterStageChange(' in stage_observer and \
       'needsStageRefresh = true' in stage_observer and \
       'refreshWhenReady()' in stage_observer, \
    "Refresh payment preflight when the deal advances so next actions do not stay stale."
assert 'needsStageRefresh || needsForegroundRefresh' in block(status, '@MainActor private func refreshWhenReady()'), \
    "Defer stage refreshes while an action/load is running or the app is backgrounded."

assert "brandDispute: true" in block(status, "static func isRelevant("), \
    "Keep the payment summary visible during an active deal review."
assert "pendingAttempt != nil && activeStage == .brandDispute" in status, \
    "Do not expose a saved payment retry while a deal is under review."
brand_actions = block(status, "@ViewBuilder private func brandActions(")
assert "if activeStage == .inProgress || activeStage == .paymentDue || activeStage == .paymentInProgress" in brand_actions and \
       ".brandDispute" not in brand_actions, \
    "Keep Brand payment actions limited to active work/payment stages, excluding the review stage."

refresh = block(status, "@MainActor private func refresh()")
assert "let requestedDealID = dealID" in refresh and \
       "loadedDealID != requestedDealID" in refresh and \
       refresh.count("isCurrentRefresh(") >= 1 and \
       refresh.count("refreshResultStillOwned(") >= 2, \
    "Check live identity after both successful and failed payment status requests."
assert "clearPaymentContext()" in refresh and \
       "loadedUserID != actor.id" in refresh, \
    "Clear payment and retry state when the selected deal or signed-in actor changes."
refresh_owner_guard = block(status, "@MainActor private func refreshResultStillOwned(")
assert "auth.session.user.id" in refresh_owner_guard and \
       "DealPaymentAuthContextPolicy.acceptsRefreshResult(" in refresh_owner_guard and \
       "clearForIdentityChange()" in refresh_owner_guard and \
       "await refresh()" in refresh_owner_guard, \
    "A stale payment response must clear the old owner's context and reload the current session."

perform = block(status, "@MainActor private func perform(_ action:")
assert "let requestedDealID = attempt.dealID" in perform and \
       "let requestedUserID = userID" in perform and \
       perform.count("isCurrentAction(") >= 6, \
    "Apply payment action results only to the deal and actor that started them."
assert "finishPaymentAttempt(" in perform and "ownerID: requestedUserID" in perform, \
    "Finish only the exact attempt for the actor who started the payment action."
finish_attempt = block(status, "@MainActor private func finishPaymentAttempt(")
assert "guard pendingAttempt == attempt," in finish_attempt and \
       "currentSession?.user.id) == ownerID" in finish_attempt and \
       "DealPaymentActionAttemptStore.clear(attempt, userID: ownerID)" in finish_attempt, \
    "Clear only the same saved attempt from its owner's deal-scoped Keychain entry."
completion_begin = block(status, "@MainActor private func begin(_ action:")
assert "details?.contract_version == expectedVersion" in completion_begin and \
       "activeStage == operation.expectedStage" in completion_begin, \
    "Completion attempts must begin only from the operation's matching signed deal stage and version."
assert "completionContractVersion: action.completionOperation == nil ? nil : expectedVersion" in completion_begin
assert completion_begin.index("DealPaymentActionAttemptStore.save(attempt") < \
       completion_begin.index("await perform(action, retry: false)"), \
    "Persist the exact versioned attempt before its first completion submission."

attempt_query = block(status, "private static func query(userID: UUID, dealID: UUID)")
assert '"\\(userID.uuidString.lowercased()):\\(dealID.uuidString.lowercased())"' in attempt_query, \
    "Keychain retries must be isolated by both signed-in owner and deal."
assert "DealPaymentActionAttemptStore.load(\n                    userID: actor.id, dealID: requestedDealID" in refresh, \
    "Restore the retry only from the current owner's and selected deal's Keychain slot."

perform_completion = block(status, "@MainActor private func performCompletion(")
receipt_lookup = perform_completion.index("completionReceipt(for: attempt, operation: operation, ownerID: ownerID)")
assert perform_completion.index("if retry {") < receipt_lookup
assert receipt_lookup < perform_completion.index("if receipt != nil || attempt.completionContractVersion == nil { return receipt }")
assert "catch let error as PostgrestError where error.code == \"PGRST202\"" in perform_completion and \
       "&& attempt.completionContractVersion == nil" in perform_completion, \
    "Only a legacy attempt may use the old mutation RPC when the receipt reader is absent."
versioned_submit = perform_completion.index("if let version = attempt.completionContractVersion")
legacy_switch = perform_completion.index("switch operation", versioned_submit)
assert receipt_lookup < versioned_submit < perform_completion.index("DealPaymentsService.submitCompletion(", versioned_submit) < legacy_switch
assert "expectedContractVersion: version" in perform_completion
assert "DealPaymentsService.markCompletion(" in perform_completion[legacy_switch:]
assert "DealPaymentsService.approveCompletion(" in perform_completion[legacy_switch:]

completion_receipt = block(status, "private func completionReceipt(")
assert "expectedContractVersion: attempt.completionContractVersion" in completion_receipt and \
       "requestID: attempt.requestID" in completion_receipt and \
       "expectedOwnerID: ownerID" in completion_receipt, \
    "Receipt-first recovery must use the saved request, deal, version, and current owner."
reconcile = block(status, "@MainActor private func reconcilePendingAttempt(")
reconcile_completion = reconcile[:reconcile.index("let operationConfirmed:")]
assert reconcile_completion.index("if let operation = attempt.action.completionOperation") < \
       reconcile_completion.index("completionReceipt(for: attempt, operation: operation, ownerID: actorID)") < \
       reconcile_completion.index("if let receipt") < reconcile_completion.rindex("return"), \
    "Restoration must reconcile completion receipts before considering other payment state."
assert "latest.stage" not in reconcile_completion and "latest.resulting_stage" not in reconcile_completion, \
    "A changed deal stage alone cannot infer that a saved completion succeeded."

recover_completion = block(status, "@MainActor private func recoverCompletionFailure(")
assert "let receipt = try? await completionReceipt(for: attempt, operation: operation, ownerID: ownerID)" in recover_completion
assert "pendingAttempt == attempt" in recover_completion and \
       "isCurrentAction(dealID: attempt.dealID, userID: ownerID, contextGeneration: contextGeneration)" in recover_completion and \
       "CosignBackend.client.auth.currentSession?.user.id) == ownerID" in recover_completion, \
    "Ambiguous recovery may update only the same saved request and live owner context."
completion_rejection = block(recover_completion, "if let message = DealPaymentStatusCopy.completionFailureMessage(")
assert "code: error.code ?? \"\", message: error.message" in " ".join(completion_rejection.split()) and \
       "feedback = message" in completion_rejection, \
    "Tell Creators when the server explicitly rejects completion for unmet prerequisites."
assert "DealPaymentActionAttemptStore.clear" not in completion_rejection and \
       "pendingAttempt = nil" not in completion_rejection, \
    "Keep the exact idempotent completion request available to retry after prerequisites are met."

completion_receipt_api = block(service, "static func completionReceipt(")
completion_submit_api = block(service, "static func submitCompletion(")
completion_result_api = block(service, "private static func completionResult(")
assert '"get_my_deal_completion_receipt"' in completion_receipt_api
assert '"submit_my_deal_completion_action"' in completion_submit_api
assert "expectedContractVersion: Int" in completion_submit_api and \
       "expectedContractVersion: expectedContractVersion" in completion_submit_api
assert "p_expected_contract_version: expectedContractVersion" in completion_result_api
assert "verifyOwner(context, expectedOwnerID: expectedOwnerID)" in completion_result_api
assert "ownerRequestContext(expectedOwnerID: expectedOwnerID, expectedSession: expectedSession)" in completion_result_api
assert "verifySession(context, expectedSession: expectedSession)" in completion_result_api
assert "contractVersion: expectedContractVersion, requestID: requestID" in completion_result_api, \
    "The modern server response must prove the exact saved request and contract version."
assert "rows.count == 1" in completion_result_api and "if rows.isEmpty { return nil }" in completion_result_api

obligation_receipt_api = block(service, "static func obligationReceipt(")
assert '"get_my_deal_obligation_receipt"' in obligation_receipt_api and \
       "p_deal_id: dealID" in obligation_receipt_api and \
       "p_expected_contract_version: expectedContractVersion" in obligation_receipt_api and \
       "p_request_id: requestID" in obligation_receipt_api and \
       "verifyOwner(context, expectedOwnerID: expectedOwnerID)" in obligation_receipt_api and \
       "rows.count == 1" in obligation_receipt_api and \
       "receipt.matches(dealID: dealID, contractVersion: expectedContractVersion, requestID: requestID)" in obligation_receipt_api, \
    "The read-only obligation receipt must be owner-pinned and accept only one exact saved request receipt."
assert "if rows.isEmpty { return nil }" in obligation_receipt_api and \
       "throw DealPaymentsServiceError.mismatchedResult" in obligation_receipt_api, \
    "Missing receipts stay unconfirmed and a mismatched or ambiguous result cannot prove success."
create_obligation_api = block(service, "static func createObligation(")
assert "p_deal_id: dealID" in create_obligation_api and \
       "p_expected_contract_version: expectedContractVersion" in create_obligation_api and \
       "p_request_id: requestID" in create_obligation_api and \
       "verifyOwner(context, expectedOwnerID: expectedOwnerID)" in create_obligation_api and \
       "result.deal_id == dealID" in create_obligation_api and \
       "result.contract_version == expectedContractVersion" in create_obligation_api, \
    "The mutation fallback must remain pinned to the same actor, deal, signed version, and request key."

record_obligation = block(status, "@MainActor private func recordObligation(")
assert record_obligation.index("if retry {") < \
       record_obligation.index("obligationReceipt(for: attempt, ownerID: ownerID)") < \
       record_obligation.index("DealPaymentsService.createObligation(") and \
       "if try await obligationReceipt(for: attempt, ownerID: ownerID) != nil { return }" in record_obligation and \
       'error.code == "PGRST202"' in record_obligation, \
    "Explicit retry checks the exact receipt first and uses the idempotent old-backend fallback only when the reader is absent."
assert "pendingAttempt == attempt" in record_obligation and \
       "isCurrentAction(dealID: attempt.dealID, userID: ownerID, contextGeneration: contextGeneration)" in record_obligation and \
       "expectedOwnerID: ownerID" in record_obligation and \
       "expectedContractVersion: attempt.expectedVersion" in record_obligation and \
       "requestID: attempt.requestID" in record_obligation, \
    "A retry mutation is allowed only for the exact still-current owner and saved attempt."

recover_obligation = block(status, "@MainActor private func recoverObligationFailure(")
assert recover_obligation.index("let receipt = try? await obligationReceipt(for: attempt, ownerID: ownerID)") < \
       recover_obligation.index("if receipt != nil {") < \
       recover_obligation.index("feedback = \"Obligation status is unconfirmed.") and \
       "await finishRecordedObligation(attempt, ownerID: ownerID, contextGeneration: contextGeneration)" in recover_obligation and \
       "pendingAttempt == attempt" in recover_obligation and \
       "isCurrentAction(dealID: attempt.dealID, userID: ownerID, contextGeneration: contextGeneration)" in recover_obligation and \
       "auth.currentSession?.user.id) == ownerID" in recover_obligation, \
    "Lost-ack recovery reads only the saved receipt, rechecks the owner/context, and leaves absence unconfirmed."
assert "DealPaymentsService.createObligation(" not in recover_obligation and \
       "publishCompletion(" not in recover_obligation and \
       "update(details" not in recover_obligation, \
    "Lost-ack receipt recovery must not resubmit or publish a stale obligation projection."

finish_obligation = block(status, "@MainActor private func finishRecordedObligation(")
assert finish_obligation.index("finishPaymentAttempt(") < finish_obligation.index("await refresh()") and \
       "pendingAttempt == attempt" in finish_obligation and \
       "isCurrentAction(dealID: attempt.dealID, userID: ownerID, contextGeneration: contextGeneration)" in finish_obligation, \
    "A verified acknowledgment clears only the exact attempt and refreshes the current payment projection."
reconcile_obligation = block(status, "if attempt.action == .createObligation {")
assert "obligationReceipt(for: attempt, ownerID: actorID)" in reconcile_obligation and \
       "refreshResultStillOwned(" in reconcile_obligation and \
       "pendingAttempt == attempt" in reconcile_obligation and \
       "finishPaymentAttempt(attempt, ownerID: actorID" in reconcile_obligation and \
       "Obligation status couldn’t be checked. Your request is still saved." in reconcile_obligation, \
    "Reopen checks the exact receipt under the same owner/request fence and preserves unconfirmed attempts."
assert "createObligation(" not in reconcile_obligation and "latest.obligation_id" not in reconcile_obligation, \
    "Reopen never resubmits or infers success from a different obligation in the current projection."

completion_result_model = block(service, "struct DealCompletionResult:")
assert "contractVersion.map({ contract_version == $0 }) ?? true" in completion_result_model and \
       "request_id == $0 && self.operation == operation" in completion_result_model
assert "case (.markComplete, .creatorMarkedComplete):" in completion_result_model
assert "case (.approveCompletion, .paymentDue):" in completion_result_model
assert "case (.approveCompletion, .approved):" in completion_result_model
workroom = block(completion_path.read_text(), "struct DealCompletionWorkspaceView:")
workroom_load = block(workroom, "@MainActor private func refresh() async")
workroom_action = block(workroom, "@MainActor private func perform(")
workroom_begin = block(workroom, "@MainActor private func begin(_ review:")
workroom_recovery = block(workroom, "@MainActor private func recoverSavedReceipt(")
workroom_receipt = block(workroom, "private func completionReceipt(")
workroom_finish = block(workroom, "@MainActor private func finishCompletion(")
workroom_scope = block(workroom, "@MainActor private func accepts(_ request:")
assert "workspaceID: scope.workspaceID" in workroom_load and "expectedSession: scope.session" in workroom_load
assert workroom_load.index("DealPaymentActionAttemptStore.load(") < workroom_load.index("await recoverSavedReceipt(")
assert workroom_recovery.index("completionReceipt(for: attempt, in: scope)") < \
       workroom_recovery.index("accepts(request, in: scope), savedAttempt == attempt, let result") < \
       workroom_recovery.index("await finishCompletion(")
assert "submitCompletion(" not in workroom_load + workroom_recovery
assert "allowSubmission" not in workroom_load + workroom_recovery
assert "expectedSession: scope.session" in workroom_receipt and "requestID: attempt.requestID" in workroom_receipt
assert "activeScope == scope && loadedScope == scope" in workroom_scope
assert "currentReview == review" in workroom_begin and "presenting: approvalReview" in workroom
assert workroom_begin.index("DealPaymentActionAttemptStore.save(attempt") < workroom_begin.index("await perform(attempt")
assert workroom_action.index("completionReceipt(for: attempt, in: scope)") < workroom_action.index(
    "DealPaymentsService.completionStatus("
) < workroom_action.index("DealPaymentsService.submitCompletion(")
assert "if result == nil, let version = attempt.completionContractVersion" in workroom_action
assert "else if allowSubmission, checked.can_submit, checked.contract_version == version" in workroom_action
superseded = block(workroom_action, "if let currentVersion = checked.contract_version, currentVersion > version")
assert "completionReceipt(for: attempt, in: scope)" in superseded
assert "DealPaymentsService.submitCompletion(" not in superseded
assert "DealPaymentActionAttemptStore.clear(attempt, userID: scope.session.ownerID)" in workroom_finish
assert "onStageChange?(result.current_stage)" in workroom_finish and "result.resulting_stage" not in workroom_finish
for excluded in ("DealPaymentStatusView(", "DealPaymentsService.preflight(", "DealPaymentsService.paymentCycles(",
                 "DealPaymentsService.createObligation(", "Stripe", "DealPaymentsService.history("):
    assert excluded not in workroom, f"Completion opens without touching payment surfaces: {excluded}"

publish_completion = block(status, "@MainActor private func publishCompletion(")
assert "displayedStage = result.current_stage" in publish_completion and \
       "onStageChange?(result.current_stage)" in publish_completion, \
    "Only a server-verified completion result may update the visible deal stage."
assert "resulting_stage" not in publish_completion

for unsupported_action in (
    'Button("Pay now"', 'Button("Checkout"', 'Button("Withdraw funds"',
):
    assert unsupported_action not in status + billing, f"Unsupported payment action exposed: {unsupported_action}"

test_intent_gate = block(service, "static var stripeTestPaymentIntentPreviewEnabled")
assert 'COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW' in test_intent_gate and \
       'COSIGN_BACKEND_ENVIRONMENT' in test_intent_gate and \
       'SupabaseBackendHostPolicy.isStagingHost(host)' in test_intent_gate, \
    "Test PaymentIntent preparation must remain gated to the exact non-production Staging project."
collection_gate = block(service, "static var stripeTestPaymentCollectionPreviewEnabled")
assert 'COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW' in collection_gate and \
       'COSIGN_BACKEND_ENVIRONMENT' in collection_gate and \
       'SupabaseBackendHostPolicy.isStagingHost(host)' in collection_gate, \
    "Actual test collection must have its own default-off gate on the exact Staging project."
collection_action = block(service, "static func collectStripeTestPayment(")
assert "stripeTestPaymentCollectionPreviewEnabled" in collection_action, \
    "The collection service must enforce the separate checkout gate."
assert "obligation_id: obligationID.uuidString.lowercased()" in collection_action and \
       "reviewedQuote: StripeTestPaymentIntentReceipt" in collection_action and \
       "expected_quote_id: reviewedQuote.quote_id.uuidString.lowercased()" in collection_action and \
       "expected_payment_intent_id: reviewedQuote.payment_intent_id" in collection_action and \
       "session.matchesReviewedQuote(reviewedQuote)" in collection_action, \
    "Recheck the reviewed quote through the owner-authorized Edge function with canonical IDs."
prepare_review = block(status, "@MainActor private func reviewStripeTestPayment()")
assert 'Button("Review amount")' in brand_actions and "await reviewStripeTestPayment()" in brand_actions
assert "await continueStripeTestPayment(context, reviewedQuote: quote)" in brand_actions
assert "savedAttempt: stripeTestCheckoutAttempt" in prepare_review and "reviewSession: context.session" in prepare_review, \
    "Resuming review must pin the saved intent and quote under the exact Auth session."
assert prepare_review.index("DealPaymentsService.prepareStripeTestPaymentIntent(") \
       < prepare_review.index("matchesStripeTestInstallment(context, preflight: current)") \
       < prepare_review.index("stripeTestReviewedQuote = quote")
assert "cycle: cycle, workTitles: paymentCycleAssignmentTitles[cycle.installment_sequence]" in prepare_review
for collection_action_in_review in ("collectStripeTestPayment(", "stripeTestPaymentSheetSession =", "StripeTestCheckoutAttemptStore.save("):
    assert collection_action_in_review not in prepare_review, "Review alone must not request or persist checkout state."
review = block(status, "@MainActor private func continueStripeTestPayment(")
assert review.index("DealPaymentsService.preflight(") < \
       review.index("matchesStripeTestInstallment(context, preflight: latest)") < \
       review.index("DealPaymentsService.collectStripeTestPayment(") < \
       review.index("stripeTestPaymentSheetPresented = true"), \
    "Opening PaymentSheet must recheck the current obligation and exact intent."
assert "expectedSession: context.session" in review and \
       review.index("stripeTestPaymentSheetContext == context, stripeTestReviewedQuote == reviewedQuote") < \
       review.index("DealPaymentsService.preflight(") and \
       "clearStripeTestReview()" in review, \
    "A stale or rejected confirmation must discard its quote."
assert review.index("DealPaymentsService.collectStripeTestPayment(") < \
       review.index("DealPaymentsService.stripeTestCheckoutStatus(") < \
       review.index("StripeTestCheckoutAttemptStore.save(") < \
       review.index("stripeTestPaymentSheetPresented = true"), \
    "Persist the authorized exact attempt before presenting checkout."
assert review.index("DealPaymentsService.stripeTestCheckoutStatus(") < \
       review.rindex("isCurrentStripeTestReview(context, reviewedQuote: reviewedQuote)") < \
       review.index("stripeTestPaymentSheetPresented = true"), \
    "Recheck the reviewed Auth session after the provider result and before opening PaymentSheet."
assert review.index("stripeTestReviewedQuote = nil") < review.index("stripeTestPaymentSheetSession = verified")
review_context = block(status, "private func isCurrentStripeTestReview(")
assert "stripeTestPaymentSheetContext == context" in review_context and "isCurrentStripeTestAction(context)" in review_context
assert "matchesStripeTestInstallment(context, preflight: details)" in review_context
session_match = block(status, "private func matchesCheckoutSession(")
assert "let sessionID = session.sessionID" in session_match and "loadedCheckoutSessionID == sessionID" in session_match
assert "EmailAuthService.activeRecoveryIdentity == session" in session_match
assert 'paymentCycles.first { $0.obligation_id == details.obligation_id }' in brand_actions and \
       'cycle.installment_sequence' in brand_actions and 'cycle.installment_count' in brand_actions and \
       'cycle.due_on' in brand_actions and 'paymentCycleAssignmentTitles[cycle.installment_sequence]' in brand_actions, \
    "The checkout review must identify the exact installment and its verified signed work."
test_intent_receipt = block(service, "struct StripeTestPaymentIntentReceipt")
assert "client_secret" not in test_intent_receipt and "publishable_key" not in test_intent_receipt, \
    "The Staging review must contain no SDK credentials."
test_intent_visibility = block(status, "private func canPrepareStripeTestPaymentIntent(")
assert "stripeTestPaymentIntentPreviewEnabled" in test_intent_visibility and \
       "hasCollectablePaymentObligation(details)" in test_intent_visibility, \
    "The Staging test action must be limited to Brands with an existing obligation."
test_obligation_eligibility = block(status, "private func hasCollectablePaymentObligation(")
normalized_test_obligation_eligibility = " ".join(test_obligation_eligibility.split())
assert "role == .brand" not in test_obligation_eligibility and \
       "let obligationID = details.obligation_id" in test_obligation_eligibility and \
       "DealPaymentCycleObligationPolicy.matches(cycle, preflight: details)" in " ".join(test_obligation_eligibility.split()) and \
       "DealPaymentCycleCheckoutVerificationPolicy.hasVerifiedAssignments(" in " ".join(test_obligation_eligibility.split()) and \
       "(activeStage == .inProgress || activeStage == .paymentDue || activeStage == .paymentInProgress)" in normalized_test_obligation_eligibility and \
       ".brandDispute" not in test_obligation_eligibility, \
    "Availability copy can identify the exact due obligation for either party during active work/payment stages, excluding deal review."
work_reader = block(service, "static func paymentCycleWork(")
assert '"list_my_deal_payment_cycle_work"' in work_reader and "p_contract_version: contractVersion" in work_reader
assert 'catch let error as PostgrestError where error.code == "PGRST202"' in work_reader
assert work_reader.count("verifyOwner(context, expectedOwnerID: expectedOwnerID)") == 2
assignments = block(status, "@MainActor private func loadPaymentCycleAssignmentTitles(")
assert assignments.index("DealPaymentsService.paymentCycleWork(") < assignments.index("DealDeliverablesService.listTitles(")
assert "if !usesLegacyAssignmentReader, DealPaymentAuthContextPolicy.isAccessDenial(errorCode)" in assignments
brand_checkout_visibility = block(status, "private func canCollectStripeTestPayment(")
assert "role == .brand" in brand_checkout_visibility and \
       "stagingCheckoutAvailableForCurrentObligation(details)" in brand_checkout_visibility, \
    "Only Brands may see the actual Staging checkout action."
staging_checkout_availability = block(status, "private func stagingCheckoutAvailableForCurrentObligation(")
assert "stripeTestPaymentCollectionPreviewEnabled" in staging_checkout_availability and \
       "hasCollectablePaymentObligation(details)" in staging_checkout_availability, \
    "Checkout availability copy must remain bound to the default-off Staging collection gate and exact obligation."
test_collection_visibility = block(status, "private func canCollectStripeTestPayment(")
assert "stagingCheckoutAvailableForCurrentObligation(details)" in test_collection_visibility, \
    "The checkout button must stay hidden unless actual Staging collection is enabled."
assert "if canCollectStripeTestPayment(details)" in status and \
       "if canPrepareStripeTestPaymentIntent(details)" in status, \
    "Test checkout and non-settling PaymentIntent preparation must render under separate gates."
assert "StripeTestPaymentSheetAdapter.swift" in project and \
       "StripeTestPaymentSheetAdapter.swift in Sources" in project, \
    "The Stripe PaymentSheet adapter must stay included in the native app target."
assert '<key>COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW</key>' in info_plist and \
       'COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW' in project_yml and \
       'COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW = NO' in project, \
    "Actual checkout must have an explicit default-off bundle/build setting."
assert 'session.mode == "test"' in adapter and \
       'session.publishable_key.range(' in adapter and \
       'paymentIntentClientSecret: session.client_secret' in adapter, \
    "The PaymentSheet adapter must validate Staging test credentials before presenting Stripe."
assert 'StripeLiveCheckout.swift in Sources' in project and 'COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT: NO' in project_yml
assert '<key>COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT</key>' in info_plist
live_route = block(status, 'private var liveCheckoutScope:')
assert 'role == .brand' in live_route and 'loadedCheckoutSessionID == sessionID' in live_route
live_target = block(status, 'private func liveCheckoutTarget(')
assert 'hasCollectablePaymentObligation(details)' in live_target and 'currentBrandVerificationBlock == nil' in live_target
live_continue = block(live_checkout, 'private func continueCheckout()')
assert live_continue.index('collectStripeLiveCheckout(') < live_continue.index('stripeLiveCheckoutStatus(attempt, scope: scope)') \
    < live_continue.index('StripeLiveCheckoutAttemptStore.save(attempt, ownerID: scope.ownerID)') \
    < live_continue.index('isPresenting = true')
live_collect = block(service, 'static func collectStripeLiveCheckout(')
assert live_collect.index('verifyLiveCheckoutTarget(') < live_collect.index('expected_quote_id: reviewed.quote_id')
assert 'expected_payment_intent_id: reviewed.payment_intent_id' in live_collect and 'session.quote.matchesReviewedQuote(reviewed)' in live_collect
assert 'get_my_stripe_live_checkout_status' in block(service, 'static func stripeLiveCheckoutStatus(')
assert 'context.sessionID == scope.sessionID' in block(service, 'private static func verifyLiveCheckoutScope(')
test_intent_action = block(status, "@MainActor private func prepareStripeTestPaymentIntent()")
assert "DealPaymentsService.prepareStripeTestPaymentIntent(" in test_intent_action and \
       "authenticatedOwnerMatches(requestedOwnerID)" in test_intent_action and \
       "expectedOwnerID: requestedOwnerID" in test_intent_action, \
    "The non-settling Staging PaymentIntent request must remain owner-pinned."

for text in (
    'CreatorDealsPaymentPresentation.message(',
    'payment: paymentValue,',
    'paymentFailed: paymentFailed,',
    'Payment status unavailable.',
    'Historical Brand transfer report; provider hasn’t confirmed receipt.',
    'Historical transfer report withdrawn; receipt remains unconfirmed.',
    'Payment received; awaiting clearance.',
    'Payment cleared.',
    'Payment returned to the Brand.',
    'See the deal’s Payment section for status and available checkout. Keep payment in Cosign.',
    'Awaiting Brand review.',
    'Signed payment obligation not recorded.',
    'Payment actions are paused during deal review.',
    'case .approved: "Completion approved"',
    'case .paymentInProgress: "Payment in progress"',
):
    assert text in creator_deals, f"Missing truthful Creator deal payment presentation: {text}"

for text in (
    "Payment status shows whether checkout is available; keep payment in Cosign.",
    "Checkout is available only when that exact obligation is eligible; keep payment in Cosign.",
):
    assert text in brand_contract_service, f"Missing contract payment disclosure: {text}"
for text in (
    "Payment status shows whether checkout is available; keep payment in Cosign.",
    "Checkout is available only when that exact obligation is eligible; keep payment in Cosign.",
    "Check Payment status for checkout eligibility; keep payment in Cosign.",
):
    assert text in brand_contract_view, f"Missing Brand contract payment summary: {text}"

accepted_work_list = block(brand_contract_view, "private var acceptedWorkList:")
contracts_header_start = brand_contract_view.index("if !workspaceHeaderIsPresented {")
contracts_header_end = brand_contract_view.index("contractsHero", contracts_header_start)
contracts_header = brand_contract_view[contracts_header_start:contracts_header_end]
contracts_brand_name_start = contracts_header.index("Text(brandName).font(.caption.weight(.semibold))")
contracts_brand_name_end = contracts_header.index(".frame(minHeight: 44)", contracts_brand_name_start)
contracts_brand_name = contracts_header[contracts_brand_name_start:contracts_brand_name_end]
assert ".lineLimit(" not in contracts_brand_name and \
       ".fixedSize(horizontal: false, vertical: true)" in contracts_brand_name, \
    "The Brand contracts header must wrap the full workspace name."
contract_row = block(brand_contract_view, "private func contractRow(_ contract: BrandContractCard)")
assert '.lineLimit(' not in contract_row and \
       '.fixedSize(horizontal: false, vertical: true)' in contract_row, \
    "Accepted-work cards must show full Creator display names and handles."
refresh_failure_start = accepted_work_list.index("} else if failed {")
refresh_failure_end = accepted_work_list.index('Text("Accepted work")', refresh_failure_start)
refresh_failure_row = accepted_work_list[refresh_failure_start:refresh_failure_end]
assert 'Button("Retry") { Task { await refresh() } }' in refresh_failure_row and \
       '.disabled(loading)' in refresh_failure_row and \
       '.frame(' in refresh_failure_row and \
       'minWidth: dynamicTypeSize.isAccessibilitySize ? 44 : 0' in refresh_failure_row and \
       'minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 0' in refresh_failure_row and \
       '.contentShape(Rectangle())' in refresh_failure_row and \
       '.accessibilityLabel("Retry contract refresh")' in refresh_failure_row and \
       '.accessibilityHint("Reloads accepted contracts and their latest agreement statuses.")' in refresh_failure_row, \
    "Brand contract refresh retry must retain its callback and disabled state with a 44pt accessibility target."

for rpc in (
    "get_deal_payment_preflight", "create_deal_payment_obligation",
    "mark_deal_completion", "approve_deal_completion",
    "get_my_deal_completion_receipt", "submit_my_deal_completion_action",
    "record_brand_payment_submission", "record_brand_payment_submission_cancellation",
):
    assert f'"{rpc}"' in service, f"Missing provider-neutral server operation: {rpc}"

for method in (
    "private func money(_ minor: Int64, currency: String) -> String",
):
    assert "DealPaymentCurrencyPresentation.amount(minor, currencyCode: currency)" in block(status, method), \
        "Payout amounts must retain an explicit currency code."
currency_policy = block(service, "enum DealPaymentCurrencyPresentation {")
assert 'formatter.numberStyle = .currencyISOCode' in currency_policy and \
       'fractionDigits(currencyCode: String)' in currency_policy, \
    "Use localized currency-code formatting and currency-specific minor-unit scales."
quote_line = block(status, "private func paymentQuoteLine(")
assert 'if dynamicTypeSize.isAccessibilitySize' in quote_line and \
       'VStack(alignment: .leading, spacing: 3)' in quote_line and \
       'HStack(spacing: 12)' in quote_line, \
    "Fee-breakdown labels and amounts must stack at accessibility sizes and retain the compact standard row."
assert quote_line.count('.fixedSize(horizontal: false, vertical: true)') == 2 and \
       'Spacer(minLength: 8)' in quote_line, \
    "Keep long fee labels and amounts vertically flexible while preserving standard spacing."

payment_schedule = block(status, "private var paymentScheduleSection: some View")
cycle_accessibility_branches = [
    branch.split("} else {", 1)[0]
    for branch in payment_schedule.split("if dynamicTypeSize.isAccessibilitySize")[1:]
]
assert len(cycle_accessibility_branches) == 2 and all(
    "VStack(alignment: .leading, spacing: 3)" in branch and
    branch.count('.fixedSize(horizontal: false, vertical: true)') == 2
    for branch in cycle_accessibility_branches
), "Cycle amount and due/status pairs must stack with flexible text at accessibility sizes."
assert payment_schedule.count('HStack(alignment: .firstTextBaseline, spacing: 8)') == 2 and \
       payment_schedule.count('Spacer(minLength: 4)') == 2 and \
       'Text("Payment \\(cycle.installment_sequence)")' in payment_schedule and \
       'cycle.due_on.map(paymentDueDateLabel) ?? "On completion"' in payment_schedule and \
       'Text(cycle.statusTitle)' in payment_schedule and \
       'deal.payment.cycle.' in payment_schedule, \
    "Keep compact standard rows, cycle copy, status value, and existing cycle identity."
schedule_heading, schedule_rows = payment_schedule.split("ForEach(paymentCycles)", 1)
assert '.accessibilityIdentifier("deal.payment.schedule")' in schedule_heading and \
       '.accessibilityIdentifier("deal.payment.schedule")' not in schedule_rows and \
       '.accessibilityIdentifier("deal.payment.cycle.\\(cycle.installment_sequence)")' in schedule_rows, \
    "Tag only the heading so the schedule container cannot replace the separate identifiers of each row."

deliverable_cycle_picker = block(brand_contract_view, "private func deliverableCyclePicker(")
assert '.frame(minHeight: 44)' in deliverable_cycle_picker and \
       '.contentShape(Rectangle())' in deliverable_cycle_picker, \
    "Each payment's assigned-work menu must have a full 44pt hit area."
assert '.lineLimit(' not in deliverable_cycle_picker and \
       '.fixedSize(horizontal: false, vertical: true)' in deliverable_cycle_picker, \
    "The selected deliverable-title summary must show every assigned item instead of clipping after two lines."
assert 'toggleDeliverable(item.deliverable_id, in: installment.sequence - 1)' in deliverable_cycle_picker and \
       '.accessibilityLabel("Work assigned to payment \\(installment.sequence)")' in deliverable_cycle_picker and \
       '.accessibilityHint("Select one or more pinned campaign deliverables.' in deliverable_cycle_picker, \
    "Keep the existing assignment action and accessible payment-specific description."
template_card = block(brand_contract_view, "private func templateCard(_ template: BrandContractTemplate)")
assert 'if let terms = template.additional_terms, !terms.isEmpty' in template_card and \
       'Text(terms).font(.caption).foregroundStyle(ink)' in template_card and \
       '.fixedSize(horizontal: false, vertical: true)' in template_card and \
       '.lineLimit(' not in template_card, \
    "Contract-template additional terms must wrap fully so the preview does not hide legal copy."

models = "import Foundation\n\nenum PaymentLifecycle {\n    static let maximumSafeMinorUnits: Int64 = 9_007_199_254_740_991\n    static let maximumInstallments = 52\n}\n\n"
models += "enum CosignDealStage: String, Decodable {\n    case acceptedOrOutreach = \"accepted_or_outreach\"\n    case contractPending = \"contract_pending\"\n    case signedPreStart = \"signed_pre_start\"\n    case inProgress = \"in_progress\"\n    case creatorMarkedComplete = \"creator_marked_complete\"\n    case approved\n    case paymentDue = \"payment_due\"\n    case paymentInProgress = \"payment_in_progress\"\n    case completed, brandDispute = \"brand_dispute\", readOnlyArchive = \"read_only_archive\"\n}\n\n"
models += "enum DealDeliverableActorRole {\n    case creator, brand\n}\n\n"
models += block(billing, "struct BrandBillingScope:") + "\n\n"
for marker in (
    "enum DealPaymentHistoryEventType:",
    "enum DealPaymentFundingStatus:",
    "enum DealPaymentSubmissionStatus:",
    "enum DealPaymentCycleState:",
    "enum DealPaymentLiveReversalState:",
    "struct DealPaymentCycleWork:",
    "struct DealPaymentTestAdjustment:",
    "struct DealPaymentCycle:",
    "enum DealPaymentTimestamp {",
    "struct DealPaymentHistoryEvent:",
    "enum DealPaymentCurrencyPresentation {",
    "struct DealPaymentPreflight:",
    "struct DealObligationReceipt:",
    "func isValidBrandPaymentQuote(",
    "struct StripeTestPaymentIntentReceipt:",
    "struct StripeTestPaymentCollectionSession:",
    "struct StripeTestCheckoutAttempt:",
    "enum StripeTestCheckoutStatus:",
    "struct DealPaymentObligation:",
    "struct BrandPaymentSubmissionResult:",
    "struct BrandPaymentSubmissionCancellationResult:",
):
    models += block(service, marker) + "\n\n"
for marker in (
    'enum StripeLiveCheckoutAvailability', 'struct StripeLiveCheckoutScope:', 'struct StripeLiveCheckoutTarget:',
    'struct StripeLivePaymentQuote:', 'struct StripeLivePaymentCollectionSession:',
    'struct StripeLiveCheckoutAttempt:', 'enum StripeLiveCheckoutStatus:',
):
    models += block(live_checkout, marker) + "\n\n"
models += block(service, 'private struct StripeLiveCheckoutRequest:').replace('private ', '', 1) + "\n\n"
models += 'enum EmailRecoverySessionPolicy { struct Identity: Equatable { let ownerID: UUID; let sessionID: UUID? } }\n\n'
models += block(status, 'private struct StripeTestPaymentSheetContext:').replace('private ', '', 1) + "\n\n"
models += "struct StripeTestInstallmentFixture {\n"
models += "    let paymentCycles: [DealPaymentCycle]\n    let paymentCycleAssignmentTitles: [Int: [String]]\n"
models += block(status, 'private func matchesStripeTestInstallment(').replace('private ', '', 1) + "\n}\n\n"
for marker in (
    "struct BrandPaymentVerificationHandoff:",
    "struct DealPaymentPhaseSummary:",
    "enum DealPaymentAuthContextPolicy",
    "enum DealPaymentStatusRefreshPolicy",
    "enum DealPaymentStatusCopy",
    "enum DealPaymentCycleObligationPolicy",
    "enum DealPaymentCycleCheckoutVerificationPolicy",
):
    models += block(status, marker) + "\n\n"
models += block(creator_deals, "enum CreatorDealsPaymentPresentation") + "\n\n"
for marker in (
    "enum DealCompletionOperation:",
    "struct DealCompletionResult:",
    "struct DealCompletionStatus:",
    "private struct DealCompletionRequestParameters:",
):
    declaration = block(service, marker)
    if declaration.startswith("private "):
        declaration = declaration.replace("private ", "", 1)
    models += declaration + "\n\n"
for marker in (
    "enum DealPaymentAction:",
    "struct DealPaymentActionAttempt:",
):
    declaration = block(status, marker).replace("private ", "", 1)
    models += declaration + "\n\n"
due_date_label = block(status, "private func paymentDueDateLabel(_ value: String)")
due_date_label = due_date_label.replace(
    "private func paymentDueDateLabel", "static func paymentDueDateLabel", 1
)
models += "enum DealPaymentDueDatePresentation {\n" + due_date_label + "\n}\n\n"
model_path.write_text(models)
print("Deal payment status UI and API contracts passed.")
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$model_source" \
    "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift" \
    "$repo_root/ios/tests/deal-payment-status/DealPaymentStatusTests.swift" \
    -o "$test_dir/deal-payment-status-tests"
TZ=America/Los_Angeles "$test_dir/deal-payment-status-tests"
sh "$repo_root/ios/tests/stripe-test-checkout-session/run.sh"
sh "$repo_root/ios/tests/deal-completion-session/run.sh"
sh "$repo_root/ios/tests/deal-completion-dispute-context/run.sh"
