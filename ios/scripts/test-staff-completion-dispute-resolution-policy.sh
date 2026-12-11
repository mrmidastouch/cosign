#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/StaffDealCompletionDisputesView.swift"
service="$repo_root/ios/Cosign/Sources/DealCompletionDisputesService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-staff-dispute-policy.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$view" "$service" "$test_dir" <<'PY'
from pathlib import Path
import sys

view, service, output = map(Path, sys.argv[1:])

def declaration(source, marker):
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
    raise SystemExit(f"Unclosed declaration: {marker}")

(output / "StaffCompletionDisputeResolutionPolicy.swift").write_text(
    "import Foundation\n\n" + declaration(view.read_text(), "enum StaffCompletionDisputeResolutionPolicy {") + "\n"
)
source = service.read_text()
recovery = [declaration(source, marker) for marker in (
    "enum DealCompletionDisputeStatus:",
    "struct StaffDealCompletionDisputeResolutionAttempt:",
    "enum DealCompletionDisputeError:",
    "enum DealCompletionDisputeAttemptStoreError:",
    "enum StaffDealCompletionDisputeAttemptStore {",
)]
recovery.append("enum StaffDisputeErrorMapping {\n" + declaration(source, "private static func mapped(") + "\n"
                "static func classify(_ error: Error) -> DealCompletionDisputeError { mapped(error) }\n}")
(output / "StaffCompletionDisputeRecovery.swift").write_text("import Foundation\n\n" + "\n\n".join(recovery) + "\n")
PY

cat > "$test_dir/StaffCompletionDisputeResolutionPolicyTests.swift" <<'SWIFT'
import Foundation

@main
struct StaffCompletionDisputeResolutionPolicyTests {
    static func main() throws {
        let filedAt = "2026-04-01T12:30:00Z"
        guard let filed = ISO8601DateFormatter().date(from: filedAt) else {
            fatalError("Test fixture timestamp did not parse")
        }
        let window = StaffCompletionDisputeResolutionPolicy.creatorResponseWindow

        precondition(!StaffCompletionDisputeResolutionPolicy.canResolve(
            status: "open", filedAt: filedAt, now: filed.addingTimeInterval(window - 1)
        ), "An unanswered case must remain blocked until the full response window expires.")
        precondition(StaffCompletionDisputeResolutionPolicy.canResolve(
            status: "open", filedAt: filedAt, now: filed.addingTimeInterval(window)
        ), "An unanswered case becomes reviewable at the exact deadline.")
        precondition(StaffCompletionDisputeResolutionPolicy.canResolve(
            status: "creator_responded", filedAt: filedAt, now: filed
        ), "A Creator response makes the case reviewable before the deadline.")
        precondition(!StaffCompletionDisputeResolutionPolicy.canResolve(
            status: "creator_upheld", filedAt: filedAt, now: filed.addingTimeInterval(window * 2)
        ), "A resolved case must not be reopened for staff resolution.")
        precondition(!StaffCompletionDisputeResolutionPolicy.canResolve(
            status: "unknown", filedAt: filedAt, now: filed.addingTimeInterval(window * 2)
        ), "Unknown states must fail closed.")
        precondition(!StaffCompletionDisputeResolutionPolicy.canResolve(
            status: "open", filedAt: "not-a-timestamp", now: filed.addingTimeInterval(window * 2)
        ), "An invalid filing timestamp must fail closed.")
        precondition(!StaffCompletionDisputeResolutionPolicy.responseWindowClosed(
            filedAt: "not-a-timestamp", now: filed.addingTimeInterval(window * 2)
        ), "An invalid timestamp must not be presented as an expired response window.")
        print("Staff completion dispute resolution policy tests passed.")
    }
}
SWIFT

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -parse "$view" "$service"
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/StaffCompletionDisputeResolutionPolicy.swift" \
    "$test_dir/StaffCompletionDisputeResolutionPolicyTests.swift" \
    -o "$test_dir/staff-completion-dispute-policy-tests"
"$test_dir/staff-completion-dispute-policy-tests"

"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/StaffCompletionDisputeRecovery.swift" \
    "$repo_root/ios/tests/deal-completion-dispute/StaffCompletionDisputeRecoveryTests.swift" \
    -o "$test_dir/staff-completion-dispute-recovery-tests"
"$test_dir/staff-completion-dispute-recovery-tests"

python3 - "$view" <<'PY'
from pathlib import Path
import sys

view = Path(sys.argv[1]).read_text()
pending_start = view.index('if let attempt = attempts[item.id]')
pending_end = view.index('} else if attemptRestoreFailures.contains(item.id) {', pending_start)
pending = view[pending_start:pending_end]
assert 'if dynamicTypeSize.isAccessibilitySize' in pending and \
       'VStack(alignment: .leading, spacing: 8)' in pending and \
       'HStack(spacing: 8)' in pending, \
    'Saved-decision recovery copy and Retry must stack at accessibility sizes while retaining the compact row.'
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in pending and \
       pending.count('staffCompletionDisputes.retry.\\(item.id.uuidString)') == 2, \
    'Both saved-decision retry layouts must preserve the stable identifier and 44pt target.'
error_start = view.index('private func retryPanel(_ message: String) -> some View {')
error_end = view.index('\n    private func canResolve(', error_start)
error_panel = view[error_start:error_end]
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in error_panel and \
       '.contentShape(Rectangle())' in error_panel and \
       '.accessibilityIdentifier("staffCompletionDisputes.retryLoad")' in error_panel, \
    'The load-error Retry must remain a full-width 44pt target with a stable identifier.'
assert '.fixedSize(horizontal: false, vertical: true)' in view and \
       'Text(response)' in view and 'Text(item.brand_statement)' in view, \
    'Long statements and Creator responses must retain vertical wrapping.'
load = view[view.index('private func load('):view.index('private func retry(')]
assert load.index('currentStaffSession == querySession') < load.index('StaffDealCompletionDisputeAttemptStore.pending(')
assert 'resolve(' not in load, 'Loading a saved resolution must never send it.'
assert view.index('savedDecisionsOutsidePage') < view.index('if cases.isEmpty { emptyState }')
print('Staff dispute retry layout and scoped recovery route checks passed.')
PY
