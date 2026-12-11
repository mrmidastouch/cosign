#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
sources="$repo_root/ios/Cosign/Sources"
fixture="$repo_root/ios/tests/deal-contract-lifecycle-session/DealContractLifecycleSessionTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-contract-lifecycle-session.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$sources" "$fixture" "$test_dir/CompiledTests.swift" <<'PY'
from pathlib import Path
import re
import sys

sources, fixture, output = map(Path, sys.argv[1:])
backend = (sources / "CosignBackend.swift").read_text()
lifecycle = (sources / "DealContractLifecycleService.swift").read_text()
conversation = (sources / "DealConversationView.swift").read_text()


def declaration(source, start):
    depth = 0
    for index in range(source.index("{", start), len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed declaration: {source[start:].splitlines()[0]}")


def swift_type(source, name):
    match = re.search(rf"^(?:private )?(?:enum|struct) {name}\b", source, re.MULTILINE)
    assert match, f"Missing production declaration: {name}"
    return declaration(source, match.start())


withdrawal_panel = swift_type(conversation, "BrandPreStartWithdrawalPanel")
active_session = declaration(withdrawal_panel, withdrawal_panel.index("private var activeWithdrawalSession:"))
assert "scenePhase == .active" in active_session and "observedSession.sessionID != nil" in active_session
assert "observedSession.ownerID == actorID" in active_session
assert "observedSession == EmailAuthService.activeRecoveryIdentity" in active_session
session_watch = declaration(withdrawal_panel, withdrawal_panel.index("private func watchWithdrawalSession("))
assert "auth.authStateChanges" in session_watch
assert session_watch.index("guard active != observedSession else { continue }") < \
       session_watch.index("resetWithdrawalState()") < session_watch.index("observedSession = active"), \
    "Preserve the current UI on token refresh, and discard all old controls before adopting a replacement session."
reset = declaration(withdrawal_panel, withdrawal_panel.index("private func resetWithdrawalState("))
assert all(clear in reset for clear in ("confirmation = nil", "snapshot = nil", "operationID = nil", "pending = nil"))
assert "BrandPreStartWithdrawalAttemptStore" not in reset, "Reset only the UI and keep the persisted retry key."

panel_body = declaration(withdrawal_panel, withdrawal_panel.index("var body: some View"))
assert ".task { await watchWithdrawalSession() }" in panel_body
session_task = declaration(panel_body, panel_body.index(".task(id: activeWithdrawalSession)"))
assert "await reload(session: session)" in session_task and "withdraw(" not in session_task
assert "if let pending, let snapshot, pending.matches(snapshot), stage != .readOnlyArchive" in panel_body
retry = declaration(panel_body, panel_body.index('Button("Retry withdrawal")'))
assert "reviewWithdrawal(snapshot, session: session, savedAttempt: pending)" in retry
assert "await withdraw(" not in retry, "A saved retry must be reviewed in the current session before dispatch."
review = declaration(withdrawal_panel, withdrawal_panel.index("private func reviewWithdrawal("))
assert "activeWithdrawalSession == session, !busy, snapshot == reviewed, pending == savedAttempt" in review
assert "Confirmation(snapshot: reviewed, session: session, savedAttempt: savedAttempt)" in review
confirm = declaration(panel_body, panel_body.index('Button("Confirm withdrawal"'))
assert "activeWithdrawalSession == confirmed.session" in confirm and "pending == confirmed.savedAttempt" in confirm
assert "snapshot == confirmed.snapshot, stage != .readOnlyArchive" in confirm
assert confirm.index("confirmed.savedAttempt ?? BrandPreStartWithdrawalAttempt(") < \
       confirm.index("await withdraw(attempt, session: confirmed.session)"), \
    "Explicitly retry with the stored request ID; the new attempt initializer is only for fresh confirmation."

operation_gate = declaration(withdrawal_panel, withdrawal_panel.index("private func isCurrentOperation("))
assert "!Task.isCancelled && operationID == operation && activeWithdrawalSession == session" in operation_gate
read_status = declaration(withdrawal_panel, withdrawal_panel.index("private func readStatus("))
assert "workspaceID: workspaceID, dealID: dealID, expectedActorUserID: actorID, expectedSession: session" in read_status
reload = declaration(withdrawal_panel, withdrawal_panel.index("private func reload("))
current_operation = "guard isCurrentOperation(operation, session: session) else { return }"
assert reload.index("BrandPreStartWithdrawalAttemptStore.load(") < reload.index("await readStatus(session: session)") < \
       reload.index(current_operation) < reload.index("snapshot = current"), \
    "The new session must confirm eligibility before showing a reload result or permitting retry."
assert "if let current, current.withdrawn" in reload and "recordWithdrawal(current)" in reload
assert reload.index("if let current, !pending.matches(current)") < reload.index("clearChangedWithdrawal(pending)") < \
       reload.index("else if current == nil")
assert "BrandPreStartWithdrawalAttemptStore.clear(" not in reload and "withdraw(" not in reload
reload_error = reload.split("} catch {", 1)[1]
assert current_operation in reload_error and "snapshot = nil" in reload_error
assert "clearChangedWithdrawal(" not in reload_error and "pending = nil" not in reload_error

withdraw = declaration(withdrawal_panel, withdrawal_panel.index("private func withdraw("))
assert "guard activeWithdrawalSession == session" in withdraw
assert "attempt.actorID == actorID, attempt.workspaceID == workspaceID" in withdraw and "attempt.dealID == dealID" in withdraw
assert withdraw.index("await readStatus(session: session)") < withdraw.index(current_operation) < \
       withdraw.index("guard attempt.matches(current)") < withdraw.index("BrandPreStartWithdrawalAttemptStore.save(attempt)") < \
       withdraw.index("DealContractLifecycleService.withdrawBeforeStart(attempt, expectedSession: session)") < \
       withdraw.index(current_operation, withdraw.index("DealContractLifecycleService.withdrawBeforeStart(")) < \
       withdraw.index("recordWithdrawal(BrandPreStartWithdrawalState("), \
    "Recheck current exact status before saving and submitting, and reject a late result under a replaced session."
record = declaration(withdrawal_panel, withdrawal_panel.index("private func recordWithdrawal("))
assert "BrandPreStartWithdrawalAttemptStore.clear(pending)" in record and "onWithdrawn()" in record
print("Brand pre-start withdrawal screens passed session, confirmation and persisted-retry contract checks.")

# Compile the unchanged production service and wire types against a fake Supabase transport.
types = [
    swift_type(backend, "EmailRecoverySessionPolicy"),
    swift_type((sources / "CreatorDealsService.swift").read_text(), "CosignDealStage"),
    swift_type((sources / "BrandContractsService.swift").read_text(), "BrandContractInstallmentTerm"),
    *(swift_type(lifecycle, name) for name in (
        "DealContractLifecycleState", "DealContractSignatureKind", "DealContractDraftTerms",
        "DealContractCategoryDetails", "DealContractExample", "DealContractShopImage",
        "DealContractSelectedAccount", "DealContractCommercialTerms", "DealContractLifecycleStatus",
        "DealContractLifecycleResult", "DealContractLifecycleAction", "DealContractLifecycleAttempt",
        "BrandPreStartWithdrawalState", "BrandPreStartWithdrawalAttempt", "DealContractBrandSendAttempt",
        "DealContractLifecycleError", "DealContractLifecycleActorPolicy", "DealContractLifecycleStatusParameters",
        "DealContractLifecycleReceiptParameters", "BrandPreStartWithdrawalStatusParameters",
        "BrandPreStartWithdrawalParameters", "DealContractSendParameters", "DealContractReviewParameters",
        "DealContractSignParameters", "DealContractStartParameters", "DealContractLifecycleResultExpectation",
        "DealContractLifecycleService",
    )),
]
compiled = fixture.read_text().replace("// Insert production declarations.", "\n\n".join(types))
recovery_identity = declaration(backend, backend.index("static func recoveryIdentity("))
output.write_text(compiled.replace("// Insert production recoveryIdentity.", recovery_identity))
PY

xcrun swiftc -swift-version 6 -parse-as-library -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CompiledTests.swift" -o "$test_dir/deal-contract-lifecycle-session-tests"
"$test_dir/deal-contract-lifecycle-session-tests"
