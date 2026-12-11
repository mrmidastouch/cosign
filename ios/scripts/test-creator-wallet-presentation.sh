#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
setup_source="$repo_root/ios/Cosign/Sources/CreatorStripePayoutSetupView.swift"
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -parse "$source" "$setup_source"

python3 - "$source" "$setup_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
setup_source = Path(sys.argv[2]).read_text()
start = source.index("private struct CreatorWalletView: View {")
end = source.index("\nprivate struct CampaignMixSegment", start)
wallet = source[start:end]
withdrawal_start = source.index("private struct CreatorWalletWithdrawalSection: View {")
withdrawal_end = source.index("\nstruct CreatorWalletNotificationDestination", withdrawal_start)
withdrawal = source[withdrawal_start:withdrawal_end]

assert "CreatorDealsService.list(" in wallet
assert "DealPaymentsService.preflight(" in wallet
assert "dealID: deal.deal_id, expectedOwnerID: ownerID, includingTestReceipt: true" in wallet
assert "if let title = payment.testReceiptStatusTitle { return title }" in wallet
assert 'formattedAmount(adjustment.amount_minor)' in wallet
assert "payment.obligation_id != nil" in wallet
assert "payment.amount_minor != nil" in wallet
assert "payment.currency_code != nil" in wallet
assert "payment.funding_status != nil" in wallet
assert "payment.submission_status != nil" in wallet
assert "Load earlier records" in wallet
assert "refreshable { await loadPage(reset: true) }" in wallet
assert "Historical Brand transfer report. Receipt isn’t confirmed." in wallet
assert "Receipt is recorded; clearance hasn’t been recorded." in wallet
test_wallet_copy = wallet.split('switch CreatorWalletWithdrawalBuildGate.mode() {', 1)[1].split('case nil:', 1)[0]
assert 'case .test:' in test_wallet_copy and 'Stripe Test payments and payouts use a separate, simulated balance.' in test_wallet_copy
assert 'Text("Payment tracking only")' in wallet
assert "This page shows recorded balance entries and signed payment obligations. A recorded balance does not mean funds are ready to withdraw; campaign payments and withdrawals are not live yet." in wallet
assert 'Staging payout setup does not enable withdrawals. Cosign is not sending payouts yet.' in wallet
assert 'payment.test_adjustment?.occurred_at ?? payment.status_at' in wallet
assert 'if let statusDate = record.statusDate' in wallet
assert 'Updated \\(statusDate)' in wallet
assert 'record.accessibilityDetail' in wallet
assert "Transfers are arranged directly between you and the Brand." not in wallet
assert "Cosign doesn’t hold or move funds." not in wallet
assert "No payment records yet." in wallet
assert "Minimum withdrawal: $15" not in wallet
assert "availableBalance" not in wallet
assert "Lifetime earned" in wallet and "lifetime_campaign_earnings" in wallet
assert 'accessibilityLabel("Lifetime campaign earnings \\(walletMoney(' in wallet
assert 'accessibilityLabel("Lifetime campaign earnings \\\\(walletMoney(' not in wallet
assert 'Text("Stripe")' not in wallet
assert 'detail: "Review balance activity and campaign payment records."' in source
assert "@Environment(\\.dynamicTypeSize) private var dynamicTypeSize" in withdrawal
assert "if dynamicTypeSize.isAccessibilitySize" in withdrawal
assert "private var withdrawalHistoryRefreshButton" in withdrawal
assert "startTestPayoutButton(for: record)" in withdrawal
assert "cancelWithdrawalButton(for: record)" in withdrawal
assert "dynamicTypeSize.isAccessibilitySize ? 44 : 40" in withdrawal
payment_row = wallet[wallet.index("private func paymentRow("):]
assert "if dynamicTypeSize.isAccessibilitySize" in payment_row
assert "Text(record.statusTitle)" in payment_row and "HStack(alignment: .firstTextBaseline" in payment_row
assert "ViewThatFits(in: .horizontal)" in payment_row and \
       ".fixedSize(horizontal: true, vertical: false)" in payment_row and \
       "VStack(alignment: .leading, spacing: 3)" in payment_row, \
    "Narrow standard-size payment rows must stack amount and status when the inline pair does not fit."
ledger = wallet[wallet.index("private var walletLedgerSection:"):wallet.index("private func walletMoney(")]
assert ledger.count("if dynamicTypeSize.isAccessibilitySize") >= 3
error_card = setup_source[setup_source.index("            if let errorMessage {"):setup_source.index("\n        }\n        .frame(maxWidth: .infinity, alignment: .leading)", setup_source.index("            if let errorMessage {"))]
assert "if dynamicTypeSize.isAccessibilitySize" in error_card
assert 'Button("Retry", action: retryFailedAction)' in error_card
assert ".frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)" in error_card
assert ".frame(minWidth: 44, minHeight: 44)" in error_card
assert '.accessibilityIdentifier("creator.wallet.stripe-connect.error")' in error_card
print("Creator Wallet provider-neutral presentation checks passed.")
PY
