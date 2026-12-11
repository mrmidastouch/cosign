#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
service="$repo_root/ios/Cosign/Sources/CreatorWalletLedgerService.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -frontend -parse "$source" "$service"

python3 - "$source" "$service" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()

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

def block(marker: str) -> str:
    return block_from(source, marker)

withdrawal = block("private struct CreatorWalletWithdrawalSection: View {")
quote_summary = block("private func quoteSummary(_ quote: CreatorWalletWithdrawalQuote)")
amount_row = block("private func amountRow(_ title: String, value: String)")
confirmation_copy = block(
    "private func withdrawalConfirmationCopy(for quote: CreatorWalletWithdrawalQuote)"
)
expiry_label = block("private func quoteExpiryLabel(_ quote: CreatorWalletWithdrawalQuote)")
submit = block("private func submitRequest() async {")

for expected in (
    'Text("Currency: \\(quote.currency_code)")',
    'amountRow("Requested", value: money(quote.amount_minor, quote.currency_code))',
    'amountRow("Cosign fee", value: money(quote.cosign_fee_minor, quote.currency_code))',
    'amountRow("Stripe transfer cost", value: money(quote.stripe_fee_minor, quote.currency_code))',
    'amountRow("Estimated payout", value: money(quote.payout_amount_minor, quote.currency_code))',
    'amountRow("Minimum",',
    'Quote expires \\(quoteExpiryLabel(quote))',
    '.accessibilityIdentifier("creator.wallet.withdrawal-quote")',
):
    if expected == 'amountRow("Minimum",':
        assert 'Text("Minimum \\(money(quote.minimum_amount_minor, quote.currency_code)). Quote expires' in quote_summary
    else:
        assert expected in quote_summary, f"Withdrawal quote omits verifiable detail: {expected}"

amount_ax, amount_standard = amount_row.split("if dynamicTypeSize.isAccessibilitySize {", 1)[1].split("} else {", 1)
assert "VStack(alignment: .leading, spacing: 2)" in amount_ax and \
       'Text(title).foregroundStyle(muted)' in amount_ax and \
       'Text(value).foregroundStyle(ink).monospacedDigit()' in amount_ax, \
    "Accessibility-size quote amounts must stack labels and values without truncation-prone side-by-side compression."
assert "HStack {" in amount_standard and 'Spacer(minLength: 8)' in amount_standard, \
    "Standard-size quote amounts must retain the compact label/value row."

dialog = withdrawal.split('.confirmationDialog("Confirm withdrawal request"', 1)[1].split(
    '.confirmationDialog("Cancel withdrawal request"', 1
)[0]
assert "withdrawalConfirmationCopy(for: reviewedQuote)" in dialog and \
       "pendingAttempt?.quote ?? quote" in dialog and \
       'Text("Review the current quote before requesting a payout.")' in dialog, \
    "The confirmation surface must show the active quote and fail safely if it is absent."
for expected in (
    'Currency \\(quote.currency_code)',
    'money(quote.amount_minor, quote.currency_code)',
    'money(quote.cosign_fee_minor, quote.currency_code)',
    'money(quote.stripe_fee_minor, quote.currency_code)',
    'money(quote.payout_amount_minor, quote.currency_code)',
    'Quote expires \\(quoteExpiryLabel(quote))',
    'Stripe Test mode',
    'queue your withdrawal',
):
    assert expected in confirmation_copy, f"Confirmation omits quoted withdrawal detail: {expected}"
assert 'date: .abbreviated, time: .shortened' in expiry_label and \
       '?? "soon"' in expiry_label, \
    "The quote expiry should include a calendar date and readable local time."

assert 'CreatorWalletWithdrawalAttemptStore.makeAttempt(ownerID: ownerID, quote: quote)' in submit and \
       'try CreatorWalletWithdrawalAttemptStore.save(attempt)' in submit and \
       'CreatorWalletWithdrawalService.request(attempt)' in submit, \
    "A new attempt must be persisted before the owner-bound reservation request."
assert submit.index('try CreatorWalletWithdrawalAttemptStore.save(attempt)') < \
       submit.index('CreatorWalletWithdrawalService.request(attempt)'), \
    "The exact request/quote attempt must reach device-only storage before any network write."
assert 'guard mayRetryAttempt, pendingAttempt.ownerID == ownerID else { return }' in submit and \
       'attempt = pendingAttempt' in submit and 'let retrying = pendingAttempt != nil' in submit, \
    "Retry must require the same saved owner/request/quote attempt."
assert 'if withdrawalMode == .test, cleanedUp, !retrying, record.effectivePayoutState == "not_started"' in submit and \
       'await processPayout(record, retryFailed: false, ownerID: ownerID)' in submit, \
    "Only a newly confirmed reservation may automatically start the initial Test payout."
assert 'await reconcileSavedRequest(attempt, generation: requestGeneration)' in submit, \
    "Uncertain reservation outcomes must use the exact receipt path, not history-only inference."

restore = block("private func restoreAttempt(ownerID: UUID) async {")
check = block("private func checkSavedRequest(_ attempt: CreatorWalletWithdrawalAttempt) async {")
reconcile = block("private func reconcileSavedRequest(_ attempt: CreatorWalletWithdrawalAttempt, generation: Int) async {")
assert 'CreatorWalletWithdrawalAttemptStore.load(ownerID: ownerID, mode: mode)' in restore and \
       'await checkSavedRequest(pendingAttempt)' in restore, \
    "Wallet restoration must load this owner’s saved attempt and check its receipt."
assert 'CreatorWalletWithdrawalService.receipt(for: attempt)' in reconcile and \
       'finishSavedRequest(attempt, record: record)' in reconcile, \
    "Recovery must use and clear only an exact, validated server receipt."
assert 'mayRetryAttempt = true' in reconcile and \
       'Cosign couldn’t find a receipt. You can retry the same confirmed request.' in reconcile, \
    "Only an explicit null receipt may expose the same-intent retry."
assert 'isCurrentOwnerRequest(attempt.ownerID, generation: generation)' in check and \
       'pendingAttempt == attempt' in check, \
    "Receipt checks must remain fenced to the saved attempt, current owner, and generation."
assert 'isCurrentOwnerRequest(attempt.ownerID, generation: generation)' in reconcile and \
       'pendingAttempt == attempt' in reconcile, \
    "Late receipt results must be ignored after owner/attempt changes."
assert 'CreatorWalletWithdrawalService.request(' not in reconcile and \
       'CreatorWalletWithdrawalService.process(' not in reconcile, \
    "Recovery is read-only; it must never repeat reservation or start Stripe processing."
assert 'CreatorWalletWithdrawalAttemptStore.clear' not in reconcile, \
    "Only the exact Keychain attempt may be cleared after validation."

receipt = block_from(service, "static func receipt(for attempt: CreatorWalletWithdrawalAttempt) async throws -> CreatorWalletWithdrawalRecord? {")
assert 'mode == .test && error.code == "PGRST202"' in receipt and \
       'load(expectedOwnerID: attempt.ownerID)' in receipt, \
    "History fallback is allowed only when the exact receipt RPC is unavailable."
assert 'guard record.matches(attempt) else' in receipt, \
    "A returned receipt must match the saved request and quote money fields."
assert 'CreatorWalletWithdrawalIDParameters(' in receipt and \
       'p_request_id: attempt.requestID' in receipt and 'attempt.parameters' not in receipt, \
    "Exact receipt lookup must send only the one-argument request ID contract."
matches = block_from(service, "func matches(_ attempt: CreatorWalletWithdrawalAttempt) -> Bool {")
for field in ('providerMode == quote.providerMode', 'request_id == attempt.requestID', 'quote_id == quote.quote_id',
              'currency_code == quote.currency_code', 'amount_minor == quote.amount_minor',
              'cosign_fee_minor == quote.cosign_fee_minor', 'stripe_fee_minor == quote.stripe_fee_minor',
              'payout_amount_minor == quote.payout_amount_minor'):
    assert field in matches, f"Receipt matching must include {field}."

attempt_store = block_from(service, "enum CreatorWalletWithdrawalAttemptStore {")
assert 'kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly' in attempt_store and \
       'kSecAttrService' in attempt_store and 'kSecAttrAccount' in attempt_store, \
    "The pending withdrawal attempt must be stored in device-only Keychain, partitioned by owner."
assert 'guard stored == attempt else' in attempt_store and \
       'SecItemDelete(key(attempt.ownerID, mode: mode)' in attempt_store, \
    "Cleanup must delete only the exact matching saved attempt."
assert 'mode == .live ? service + ".live" : service' in attempt_store
assert 'attempt.ownerID == ownerID, attempt.quote.isValid, attempt.quote.providerMode == mode' in attempt_store
assert 'let legacyID = quote.providerMode == .test' in attempt_store

processor = block_from(service, "static func process(")
assert 'CreatorWalletWithdrawalBuildGate.mode() == .test' in processor
assert 'stripe-test-creator-withdrawal' in processor
assert 'guard withdrawalMode == .test, record.providerMode == .test' in block("private func processPayout(")
quote_method = block_from(service, "static func quote(")
assert 'CreatorStripeConnectService.status(expectedOwnerID: expectedOwnerID)' in quote_method
assert quote_method.index('try verifyOwner(context)') < quote_method.index('CreatorWalletWithdrawalOperation.quote')
assert 'quote.providerMode == mode' in quote_method
assert 'if record.effectivePayoutState == "failed" && withdrawalMode == .test' in withdrawal
assert 'else if record.effectivePayoutState == "processing" && withdrawalMode == .test' in withdrawal
assert 'else if withdrawalMode == .live && record.effectivePayoutState == "not_started"' in withdrawal
live_history = withdrawal.split('else if withdrawalMode == .live && record.effectivePayoutState == "not_started"', 1)[1].split('else if withdrawalMode == .test', 1)[0]
assert 'cancelWithdrawalButton(for: record)' in live_history and 'startTestPayoutButton' not in live_history
assert 'CreatorWalletWithdrawalAttemptStore.clear(attempt)' in submit and \
       'if isFinalReservationRejection(error)' in submit, \
    "Attempt cleanup may occur after confirmed receipt or a definitive server reservation rejection."
assert 'private var recoveryLoaded: Bool { ownerID != nil && recoveryOwnerID == ownerID }' in withdrawal and \
       'ownerRequestGeneration += 1' in withdrawal and 'pendingAttempt = nil' in withdrawal, \
    "Owner changes must hide and invalidate prior attempt UI state."
owner_request = block('private func isCurrentOwnerRequest(_ expectedOwnerID: UUID, generation: Int) -> Bool {')
assert 'ownerRequestGeneration == generation' in owner_request and \
       'CosignBackend.client.auth.currentSession' in owner_request and \
       'session.user.id == expectedOwnerID' in owner_request and \
       'testSession == EmailRecoverySessionPolicy.identity(' in owner_request, \
    "Async withdrawal actions must remain owner and generation bound."

assert 'testSession: testWithdrawalSession,\n                            refreshGeneration: generation' in source
refresh = block('.onChange(of: refreshGeneration) { _, _ in')
assert 'await loadHistory(ownerID: ownerID)' in refresh, \
    "Refreshing Wallet must refresh the withdrawal history and Test balance too."
history = block('private func loadHistory(ownerID: UUID) async {')
assert 'historyRequest = request' in history and 'testBalanceRequest = nil' in history
assert history.count('!Task.isCancelled, historyRequest == request') == 2
assert 'if historyRequest == request' in history and 'await loadTestBalances(ownerID: ownerID)' in history
assert 'testBalances != nil && !loadingHistory && testBalanceRequest == nil' in withdrawal, \
    "Test quotes must stay unavailable while their supporting reads are incomplete."

print("Creator Wallet withdrawal quote, confirmation, Keychain recovery, receipt, retry, and owner-fence checks passed.")
PY
