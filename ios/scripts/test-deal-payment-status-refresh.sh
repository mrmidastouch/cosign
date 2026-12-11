#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/DealPaymentStatusView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-payment-status.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

printf '%s\n' 'import Foundation' > "$test_dir/DealPaymentAuthContextPolicy.swift"
sed -n '/^enum DealPaymentAuthContextPolicy {/,/^}/p' \
  "$source" >> "$test_dir/DealPaymentAuthContextPolicy.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/DealPaymentAuthContextPolicy.swift" \
  "$repo_root/ios/Cosign/Tests/DealPaymentStatusRefreshPolicyTests.swift" \
  -o "$test_dir/deal-payment-status-tests"
"$test_dir/deal-payment-status-tests"

python3 - "$source" "$test_dir/RecordsMonitor.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
refresh_start = source.index("@MainActor private func refresh() async {")
refresh_end = source.index(
    "@MainActor private func refreshResultStillOwned(", refresh_start
)
refresh = source[refresh_start:refresh_end]
assert "var requestedOwnerID: UUID?" in refresh
assert "requestedOwnerID = actor.id" in refresh
assert "refreshFailureDisposition(" in refresh
assert "hasVerifiedOwner: requestedOwnerID != nil" in refresh
assert "showAuthenticationRetryState(dealID: requestedDealID)" in refresh
assert "showAuthenticationRetryState(dealID: requestedDealID, accessUnavailable: true)" in refresh
assert 'if DealPaymentAuthContextPolicy.isAccessDenial((error as? PostgrestError)?.code) {\n                    throw error' in refresh, \
    "An installment access denial must invalidate the preflight result from the same refresh."

quiet_recheck = source[
    source.index("@MainActor private func recheckBrandPaymentAccessWhileActive()"):
    source.index("@MainActor private func authenticatedOwnerMatches(")
]
for required in (
    "guard role == .brand, scenePhase == .active else { return }",
    "DealPaymentsService.preflight(",
    "guard !Task.isCancelled, isCurrentRefresh(",
    'showAuthenticationRetryState(dealID: dealID, accessUnavailable: code == "42501")',
):
    assert required in quiet_recheck, f"The open payment screen's budget recheck must include {required}"

retry_state = source[
    source.index("@MainActor private func showAuthenticationRetryState("):
    source.index("@MainActor private func refreshResultStillOwned(")
]
for required in (
    "clearPaymentContext()",
    "loadedUserID = nil",
    "failed = true",
    "loading = false",
):
    assert required in retry_state, f"Auth failure retry state must include {required}"

clear_context = source[
    source.index("@MainActor private func clearPaymentContext()"):
    source.index("@MainActor private func clearForIdentityChange()")
]
for required in ("details = nil", "userID = nil", "pendingAttempt = nil"):
    assert required in clear_context, f"Unverified payment context must clear {required}"

print("Deal payment auth-failure retry-state wiring checks passed.")

monitor = source[source.index("@MainActor private func watchRecords(in scope:"):
                 source.index("@MainActor private func load(beforeEventID:")]
assert "activeScope == scope, !Task.isCancelled" in monitor
assert "InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds" in monitor
assert "DealPaymentsService.history(" not in monitor
recheck = monitor[monitor.index("@MainActor private func recheckRecords(in scope:"):]
denial = source[source.index("@MainActor private func clearDeniedRecords(_ error:"):
                source.index("\n}\n\nstruct DealPaymentStatusView:")]
Path(sys.argv[2]).write_text("""import Foundation

struct PostgrestError: Error { let code: String }
struct Preflight: Equatable {
    var version = 1
    var amount_minor: Int? = 6250
}

@MainActor enum DealPaymentsService {
    static var read: (UUID, UUID) throws -> Preflight = { _, _ in Preflight() }
    static var readCycles: (UUID, UUID) throws -> [Int] = { _, _ in [1, 0] }

    static func preflight(dealID: UUID, expectedOwnerID: UUID) async throws -> Preflight {
        try read(dealID, expectedOwnerID)
    }

    static func paymentCycles(dealID: UUID, expectedOwnerID: UUID) async throws -> [Int] {
        try readCycles(dealID, expectedOwnerID)
    }
}

@MainActor final class RecordsMonitorFixture {
    struct Scope: Equatable {
        let dealID = UUID()
        let ownerID = UUID()
    }

    struct Snapshot {
        var preflight = Preflight()
        var cycles = [1, 0]
    }
    var activeScope: Scope? = Scope()
    var loadedScope: Scope?
    var snapshot: Snapshot? = Snapshot()
    var lastReadID: UUID? = UUID()
    var requestID: UUID?
    var failure: String?
    var reloadCount = 0

    func load() async { reloadCount += 1 }
""" + recheck.replace("@MainActor private func recheckRecords", "func recheckRecords", 1) + denial + "\n}\n")
PY

cat > "$test_dir/RecordsMonitorTests.swift" <<'SWIFT'
import Foundation

@main
enum RecordsMonitorTests {
    @MainActor static func main() async {
        let fixture = RecordsMonitorFixture()
        let scope = fixture.activeScope!
        fixture.loadedScope = scope
        DealPaymentsService.read = { dealID, ownerID in
            precondition(dealID == scope.dealID && ownerID == scope.ownerID)
            return Preflight()
        }
        DealPaymentsService.readCycles = { dealID, ownerID in
            precondition(dealID == scope.dealID && ownerID == scope.ownerID)
            return [1, 0]
        }
        await fixture.recheckRecords(in: scope)
        precondition(fixture.reloadCount == 0 && fixture.snapshot != nil)

        DealPaymentsService.readCycles = { _, _ in [1, 1] }
        await fixture.recheckRecords(in: scope)
        precondition(fixture.reloadCount == 1, "A later cycle change must reload even when preflight is identical.")

        DealPaymentsService.readCycles = { _, _ in
            fixture.lastReadID = UUID()
            return [1, 1]
        }
        await fixture.recheckRecords(in: scope)
        precondition(fixture.reloadCount == 1, "A superseded cycle read must not reload the new view.")

        DealPaymentsService.read = { _, _ in Preflight(version: 2) }
        DealPaymentsService.readCycles = { _, _ in fatalError("Changed preflight already has to reload.") }
        await fixture.recheckRecords(in: scope)
        precondition(fixture.reloadCount == 2)

        let unsigned = Preflight(amount_minor: nil)
        fixture.snapshot = .init(preflight: unsigned, cycles: [])
        DealPaymentsService.read = { _, _ in unsigned }
        await fixture.recheckRecords(in: scope)
        precondition(fixture.reloadCount == 2, "Unsigned records must not start a cycle read.")
        fixture.snapshot = .init()

        DealPaymentsService.read = { _, _ in Preflight() }
        DealPaymentsService.readCycles = { _, _ in throw PostgrestError(code: "503") }
        await fixture.recheckRecords(in: scope)
        precondition(fixture.snapshot != nil && fixture.failure == nil)

        DealPaymentsService.read = { _, _ in throw PostgrestError(code: "503") }
        await fixture.recheckRecords(in: scope)
        precondition(fixture.snapshot != nil && fixture.failure == nil)

        DealPaymentsService.read = { _, _ in
            fixture.lastReadID = UUID()
            throw PostgrestError(code: "42501")
        }
        await fixture.recheckRecords(in: scope)
        precondition(fixture.snapshot != nil, "A superseded denial must preserve the new records.")

        DealPaymentsService.read = { _, _ in
            fixture.activeScope = .init()
            throw PostgrestError(code: "42501")
        }
        await fixture.recheckRecords(in: scope)
        precondition(fixture.snapshot != nil, "A denial after navigation must leave the new view alone.")

        fixture.activeScope = scope
        DealPaymentsService.read = { _, _ in Preflight() }
        DealPaymentsService.readCycles = { _, _ in throw PostgrestError(code: "42501") }
        await fixture.recheckRecords(in: scope)
        precondition(fixture.snapshot == nil && fixture.loadedScope == nil && fixture.failure != nil)
        print("Open payment records revalidate each cycle and access, and ignore stale or transient failures.")
    }
}
SWIFT

"$swift_compiler" -sdk "$macos_sdk" -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/DealPaymentAuthContextPolicy.swift" \
  "$test_dir/RecordsMonitor.swift" "$test_dir/RecordsMonitorTests.swift" \
  -o "$test_dir/records-monitor-tests"
"$test_dir/records-monitor-tests"
