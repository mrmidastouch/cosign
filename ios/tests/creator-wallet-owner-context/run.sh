#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-wallet-owner.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

source="$repo_root/ios/Cosign/Sources/RoleDeskViews.swift"
ledger="$repo_root/ios/Cosign/Sources/CreatorWalletLedgerService.swift"
policies="$test_dir/CreatorWalletRequestContext.swift"
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)

"$swift_compiler" -parse "$source"
{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum CreatorStripeConnectMode:/,/^}/p' "$repo_root/ios/Cosign/Sources/CreatorStripePayoutSetupView.swift"
    sed -n '/^enum CreatorStripeConnectBuildGate {/,/^}/p' "$repo_root/ios/Cosign/Sources/CreatorStripePayoutSetupView.swift"
    sed -n '/^enum CreatorWalletWithdrawalBuildGate {/,/^}/p' "$ledger"
    sed -n '/^enum CreatorWalletWithdrawalOperation {/,/^}/p' "$ledger"
    sed -n '/^enum CreatorWalletRequestContext {/,/^}/p' "$source"
    sed -n '/^struct CreatorWalletLedgerBalance:/,/^private struct CreatorWalletActivityParameters:/{ /^private struct CreatorWalletActivityParameters:/d; p; }' "$ledger"
    sed -n '/^enum CreatorWalletWithdrawalError:/,/^}/p' "$ledger"
    sed -n '/^enum CreatorWalletLedgerServiceError:/,/^}/p' "$ledger"
    sed -n '/^struct CreatorWalletWithdrawalQuote:/,/^}/p' "$ledger"
    sed -n '/^struct CreatorWalletWithdrawalRecord:/,/^}/p' "$ledger"
    sed -n '/^struct CreatorWalletWithdrawalAttempt:/,/^}/p' "$ledger"
    sed -n '/^struct CreatorWalletWithdrawalRequestParameters:/,/^}/p' "$ledger"
    sed -n '/^enum DealPaymentTimestamp {/,/^}/p' "$repo_root/ios/Cosign/Sources/DealPaymentsService.swift"
} > "$policies"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$repo_root/ios/Cosign/Sources/PaymentLifecycle.swift" \
    "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift" \
    "$policies" \
    "$repo_root/ios/tests/creator-wallet-owner-context/CreatorWalletOwnerContextTests.swift" \
    -o "$test_dir/creator-wallet-owner-tests"
"$test_dir/creator-wallet-owner-tests"

python3 - "$source" "$ledger" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
ledger = Path(sys.argv[2]).read_text()
start = source.index("private struct CreatorWalletView: View {")
end = source.index("\nprivate struct CampaignMixSegment", start)
wallet = source[start:end]
destination_start = source.index("struct CreatorWalletNotificationDestination: View {")
destination = source[destination_start:source.index("\n}", destination_start)]
withdrawal_start = source.index("private struct CreatorWalletWithdrawalSection: View {")
withdrawal_end = source.index("\nprivate struct CreatorWalletView: View {", withdrawal_start)
withdrawal_section = source[withdrawal_start:withdrawal_end]

assert '.task { await watchAuthChanges() }' in wallet
assert 'for await (event, session) in client.auth.authStateChanges' in wallet
assert 'CreatorWalletRequestContext.requiresReset(' in wallet
assert 'expectedOwnerID: ownerID' in destination
assert 'if expectedOwnerID == nil {\n                        CreatorStripePayoutSetupView()\n                        CreatorWalletWithdrawalSection(' in wallet
assert 'listOwnerID != nil && !walletOwnerMatches' in wallet
load = wallet[wallet.index('private func loadPage('):wallet.index('private func paymentRecords(')]
scope_guard = load.index('guard let ownerID = CreatorWalletRequestContext.scopedOwner(')
assert scope_guard < load.index('await loadLedger(') < load.index('CreatorDealsService.list(')
assert 'resetForAuthChange(activeOwnerID: nil)' in load[scope_guard:load.index('if listOwnerID != ownerID')]
watcher = wallet[wallet.index('private func watchAuthChanges('):wallet.index('private func resetForAuthChange(')]
assert 'activeOwnerID: session?.user.id, expectedOwnerID: expectedOwnerID' in watcher
assert wallet.count('isCurrentWalletRequest(ownerID: ownerID, request: request)') >= 4
preflight = wallet[wallet.index('private func paymentRecords('):wallet.index('private func isCurrentWalletRequest(')]
assert preflight.count('isCurrentWalletRequest(ownerID: ownerID, request: request)') == 2
assert 'resetForAuthChange(activeOwnerID: activeOwnerID)' in wallet
assert 'records = []' in wallet and 'nextCursor = nil' in wallet
assert 'sessionUnavailable = activeOwnerID == nil' in wallet
assert 'ledgerOverview?.map(\\.recordedBalance)' in wallet
assert 'if overview == nil {' in wallet
assert 'CreatorWalletHistorySection(ownerID: listOwnerID' in wallet
assert 'loadedScope == activeScope' in wallet
assert wallet.count('request == requestID, activeScope == scope') == 2
assert 'Set(rows.map(\\.id)).isDisjoint(with: page.rows.map(\\.id))' in wallet
assert 'error.code == "PGRST202"' in ledger
assert 'p_before_at: before?.occurredAt' in ledger and 'p_before_id: before?.entryID' in ledger
missing_session_catch = wallet.index('} catch let error as AuthError where error == .sessionMissing {')
missing_session_recovery = wallet[missing_session_catch:wallet.index('} catch {', missing_session_catch)]
assert 'resetForAuthChange(activeOwnerID: nil)' in missing_session_recovery
assert 'failed = true' not in missing_session_recovery
for button, identifier in (
    ('Button(isWorking ? "Checking…" : "Retry payout")',
     'creator.wallet.withdrawal-history.retry-payout'),
    ('Button(isWorking ? "Checking…" : "Check payout status")',
     'creator.wallet.withdrawal-history.check-status'),
):
    start = withdrawal_section.index(button)
    end = withdrawal_section.index('} else if record.effectivePayoutState', start)
    action = withdrawal_section[start:end]
    assert '.frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 40, alignment: .leading)' in action, \
        f'{identifier} must meet a 44pt minimum at accessibility text sizes.'
    assert '.contentShape(Rectangle())' in action and \
           f'.accessibilityIdentifier("{identifier}")' in action, \
        f'{identifier} must retain a reliable hit shape and a stable UI identifier.'
test_balance_rpc = ledger[ledger.index('    static func loadTestBalances('):ledger.index('    static func process(')]
assert 'CreatorWalletWithdrawalBuildGate.mode() == .test' in test_balance_rpc
assert 'authenticatedRequestContext(expectedOwnerID: expectedSession.ownerID)' in test_balance_rpc
assert test_balance_rpc.count('context.currentSessionIdentity == expectedSession') == 2
assert '.rpc("get_my_creator_wallet_test_balances")' in test_balance_rpc
assert 'await loadTestBalances(ownerID: ownerID)' in withdrawal_section
assert 'testBalanceRequest == request' in withdrawal_section
assert '.id(testWithdrawalSession)' in wallet
assert 'testWithdrawalSession = session.map' in watcher
assert 'walletOwnerMatches && CreatorWalletWithdrawalBuildGate.mode() != .test' in wallet
assert 'Available Stripe Test balance' in withdrawal_section
assert 'if withdrawalMode == .test { await loadHistory(ownerID: attempt.ownerID) }' in withdrawal_section
print("Creator Wallet account-context and withdrawal action layout checks passed.")
PY
