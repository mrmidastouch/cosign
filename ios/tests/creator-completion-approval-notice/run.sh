#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-completion-approval-notice.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
source_dir="$repo_root/ios/Cosign/Sources"

xcrun swiftc -parse "$source_dir/InAppNotificationsService.swift" "$source_dir/InAppNotificationsView.swift"
python3 - "$source_dir" "$test_dir/CompletionApproval.swift" <<'PY'
import sys
from pathlib import Path

source_dir, output = map(Path, sys.argv[1:])
service = (source_dir / "InAppNotificationsService.swift").read_text()
backend = (source_dir / "CosignBackend.swift").read_text()
payments = (source_dir / "DealPaymentsService.swift").read_text()
view = (source_dir / "InAppNotificationsView.swift").read_text()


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
    raise AssertionError(f"Unclosed declaration: {marker}")


routes = service[service.index("enum CosignNotificationRole:"):service.index("struct InAppNotificationPage {")]
models = [
    declaration(service, "struct InAppNotificationPage {"),
    declaration(service, "enum InAppNotificationPagePolicy {"),
    declaration(service, "enum InAppNotificationsError: Error"),
    declaration(service, "struct CreatorCompletionApprovalNoticeRecord:"),
    declaration(service, "private struct CreatorCompletionApprovalNoticeParameters:"),
    declaration(service, "struct CircleJoinDecisionNoticeRecord:"),
    declaration(service, "private struct NotificationReadParameters:"),
    declaration(payments, "enum DealPaymentTimestamp {"),
    declaration(backend, "enum EmailRecoverySessionPolicy {"),
]
identity = declaration(backend, "static func recoveryIdentity(_ session: Session)")
methods = [declaration(service, marker) for marker in (
    "static func creatorCompletionApprovalNoticeRecord(", "static func circleJoinDecisionNoticeRecord(",
    "private struct OwnerRequestContext {", "private static func ownerRequestContext(",
    "private static func verifyOwner(", "private static func verifyNoticeSession(",
)]

route = view.split("case .creatorCompletionApproved(let target):", 1)[1].split("        case ", 1)[0]
assert "CosignBackend.dealCompletionEnabled || CosignBackend.dealPaymentRecordsEnabled" in route and "let listOwnerID" in route
assert "CreatorCompletionApprovalNoticeDetail(target: target, ownerID: listOwnerID)" in route
assert ".id(target.notificationID)" in route
release = declaration(view, "private var releaseDestinations:")
assert "guard CosignBackend.isProduction" in release and "completion: CosignBackend.dealCompletionEnabled" in release
detail = declaration(view, "private struct CreatorCompletionApprovalNoticeDetail: View")
active_session = declaration(detail, "private var activeSession:")
assert "observedSession.ownerID == ownerID" in active_session and "observedSession.sessionID != nil" in active_session
assert "EmailAuthService.activeRecoveryIdentity == observedSession" in active_session
assert "result.session == activeSession" in declaration(detail, "private var visibleResolution:")
detail_body = declaration(detail, "var body: some View")
legacy = detail_body.split("case .legacyCompletion:", 1)[1].split("case .unavailable:", 1)[0]
assert "DealCompletionWorkspaceView(dealID: target.dealID, workspaceID: nil, expectedOwnerID: ownerID)" in legacy
assert "CosignBackend.dealCompletionEnabled" in legacy and "approvedDetails(" not in legacy
assert ".task(id: activeSession) { await loadRecord() }" in detail_body
approved = declaration(detail, "private func approvedDetails(")
assert 'Label("Work approved"' in approved and "record.contract_version" in approved and "record.approvedDate" in approved
links = declaration(detail, "private var dealLinks:")
assert "CosignBackend.dealPaymentRecordsEnabled" in links and "Current payment records" in links
assert "DealPaymentRecordsView(dealID: target.dealID, expectedOwnerID: ownerID)" in links
load = declaration(detail, "private func loadRecord()")
assert "expectedSession: session" in load
assert 'error.code == "PGRST202"' in load and load.count("resolution = .legacyCompletion") == 1
assert '["42501", "28000"].contains(error.code)' in load and "catch InAppNotificationsError.mismatchedResult" in load
assert "catch is DecodingError" in load and "record.map(Resolution.approval) ?? .unavailable" in load
assert load.index("request == requestID, activeSession == session") < load.index("result = (session, resolution)")
print("Creator approval screens fence exact receipts, the legacy fallback, and current payment records.")

output.write_text("\n\n".join([
    "import Foundation", routes, *models,
    "enum EmailAuthService {\n" + identity + "\n}",
    "enum InAppNotificationsService {\n" + "\n\n".join(methods) + "\n}",
]) + "\n")
PY

xcrun swiftc -swift-version 6 "$test_dir/CompletionApproval.swift" \
    "$repo_root/ios/tests/creator-completion-approval-notice/CreatorCompletionApprovalNoticeTests.swift" \
    "$repo_root/ios/tests/in-app-notifications/CircleJoinDecisionNoticeSessionTests.swift" \
    -o "$test_dir/creator-completion-approval-notice-tests"
"$test_dir/creator-completion-approval-notice-tests"
