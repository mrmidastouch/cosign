#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
cd "$repo_root"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-wallet-withdrawal-preflight.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_target="$(uname -m)-apple-macosx26.0"
xcrun swiftc -target "$swift_target" \
  ios/Cosign/Sources/PaymentLifecycle.swift \
  ios/tests/wallet-withdrawal-preflight/WalletWithdrawalPreflightTests.swift \
  -o "$test_dir/wallet-withdrawal-preflight-tests"
"$test_dir/wallet-withdrawal-preflight-tests"

python3 - "$repo_root/ios/Cosign/Sources/CreatorWalletLedgerService.swift" <<'PY'
from pathlib import Path
import sys

service = Path(sys.argv[1]).read_text()
process_start = service.index("    static func process(")
process_end = service.index("\n    private static func authenticatedRequestContext(", process_start)
process = service[process_start:process_end]

assert '"get_my_creator_wallet_withdrawals"' in process, \
    "Payout processing must first resolve the saved owner-scoped withdrawal."
assert 'try verifyOwner(context)' in process, \
    "The owner must still match after reading the saved withdrawal."
assert 'records.allSatisfy({ $0.isValid && $0.providerMode == .test })' in process, \
    "Malformed saved history must block payout processing."
assert 'CreatorWalletWithdrawalBuildGate.mode() == .test' in process
assert 'Set(records.map(\\.request_id)).count == records.count' in process, \
    "Ambiguous duplicate request IDs must block payout processing."
assert 'records.first(where: { $0.request_id == requestID })' in process, \
    "Processing must use the saved record for the exact request ID."
assert 'response.isValid(for: withdrawal)' in process, \
    "The processor response must match the saved amount, net, and currency."
assert 'Set(records.map(\\.request_id)).count == records.count' in service, \
    "Wallet history loading must reject duplicate request IDs."
print("Creator Wallet payout response binding checks passed.")
PY
