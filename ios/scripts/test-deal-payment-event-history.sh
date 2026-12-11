#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/DealPaymentsService.swift"
view="$repo_root/ios/Cosign/Sources/DealPaymentStatusView.swift"
creator="$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift"
brand="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
backend="$repo_root/ios/Cosign/Sources/CosignBackend.swift"
test_source="$repo_root/ios/Cosign/Tests/DealPaymentEventHistoryTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-payment-event-history.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

xcrun swiftc -frontend -parse "$service" "$view" "$creator" "$brand" "$test_source"
python3 - "$service" "$view" "$test_dir/ExtractedModels.swift" "$creator" "$brand" \
    "$backend" "$test_source" "$test_dir/CompiledTests.swift" <<'PY'
from pathlib import Path
import re
import sys

service_path, view_path, output_path, creator_path, brand_path, backend_path, test_path, compiled_path = map(Path, sys.argv[1:])
service = service_path.read_text()
view = view_path.read_text()
creator = creator_path.read_text()
brand = brand_path.read_text()
backend = backend_path.read_text()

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
    raise AssertionError(f"Unclosed Swift block: {marker}")

models = [
    block(service, "enum DealPaymentFundingStatus:"),
    block(service, "enum DealPaymentSubmissionStatus:"),
    block(service, "enum DealPaymentHistoryEventType:"),
    block(service, "enum DealPaymentTimestamp {"),
    block(service, "struct DealPaymentHistoryEvent:"),
    block(service, "struct DealPaymentPreflight:"),
    block(service, "enum DealPaymentCycleState:"),
    block(service, "enum DealPaymentLiveReversalState:"),
    block(service, "struct DealPaymentTestAdjustment:"),
    block(service, "struct DealPaymentCycle:"),
    block(service, "struct DealPaymentCycleWork:"),
    block(service, "enum DealPaymentsServiceError:"),
    block(view, "struct DealPaymentRecordsSnapshot {"),
    block(view, "enum DealPaymentAuthContextPolicy {"),
    block(backend, "enum EmailRecoverySessionPolicy {"),
]
output_path.write_text("import Foundation\n\n" + "\n\n".join(models) + "\n")

reader = block(service, "static func history(")
primary, fallback = reader.split('catch let error as PostgrestError where error.code == "PGRST202"', 1)
assert '.rpc("list_deal_payment_event_records"' in primary
assert fallback.index('verifyOwner(context, expectedOwnerID: expectedOwnerID)') < fallback.index('.rpc("list_deal_payment_event_history"')
schedule_reader = block(service, "static func paymentCycles(")
primary, fallback = schedule_reader.split('catch let error as PostgrestError where error.code == "PGRST202"', 1)
assert '.rpc("list_deal_payment_cycle_records"' in primary
assert fallback.index('verifyOwner(context, expectedOwnerID: expectedOwnerID)') < fallback.index('.rpc("list_deal_payment_cycles"')
assert "(1...50).contains(limit)" in reader
assert "rows.count <= limit" in reader
assert "isNewestFirst" in reader and "cursorIsExclusive" in reader
assert "Set(rows.map(\\.has_more)).count <= 1" in reader
assert "rows.allSatisfy({ $0.isValid(for: dealID) })" in reader
for method in ("preflight", "paymentCycles", "paymentCycleWork", "history"):
    record_reader = block(service, f"static func {method}(")
    assert "expectedOwnerID: expectedOwnerID, expectedSession: expectedSession" in record_reader
    assert record_reader.rindex("verifyOwner(context, expectedOwnerID: expectedOwnerID)") > record_reader.rindex(".rpc(")
owner_context = block(service, "private static func ownerRequestContext(")
assert "expectedSession: expectedSession" in owner_context
assert owner_context.index("try await verifyOwner(") < owner_context.index("return context")
owner_check = block(service, "private static func verifyOwner(")
assert "if let expectedSession = context.expectedSession" in owner_check and "try verifySession(" in owner_check
session_check = block(service, "private static func verifySession(")
assert "context.sessionID == sessionID" in session_check
assert "currentSession.map(EmailAuthService.recoveryIdentity) == expectedSession" in session_check

records = block(view, "struct DealPaymentRecordsView: View {")
scope = block(records, "private var recordScope: Scope?")
assert "CosignBackend.dealPaymentRecordsEnabled" in scope and "session.ownerID == expectedOwnerID" in scope
assert "EmailAuthService.activeRecoveryIdentity == session" in scope and "session.sessionID != nil" in scope
assert "Scope(dealID: dealID, session: session)" in scope
assert "scenePhase == .active ? recordScope : nil" in block(records, "private var activeScope:")
records_body = block(records, "var body: some View {")
assert "if activeScope != nil, loadedScope == activeScope, let snapshot" in records_body
assert "if CosignBackend.dealPaymentRecordsEnabled" in records_body
reset = block(records_body, ".task(id: activeScope)")
for value in ("snapshot", "loadedScope", "failure", "requestID", "lastReadID"):
    assert f"{value} = nil" in reset
assert "loadedScope != recordScope" in reset and "if let scope = activeScope" in reset
assert ".task { await watchRecordSession() }" in records_body
watch_session = block(records, "@MainActor private func watchRecordSession(")
assert "client.auth.authStateChanges" in watch_session and "observedSession = EmailAuthService.activeRecoveryIdentity" in watch_session
poll = block(records, "@MainActor private func watchRecords(")
assert "await recheckRecords(in: scope)" in poll
assert "activeScope == scope" in poll and "Task.sleep" in poll
records_loader = block(records, "@MainActor private func load(beforeEventID:")
assert set(re.findall(r"DealPaymentsService\.(\w+)\(", records)) == {"preflight", "paymentCycles", "paymentCycleWork", "history"}
assert ".rpc(" not in records and ".functions" not in records and "DealPaymentStatusView(" not in records
assert "guard let scope = activeScope, requestID == nil else { return }" in records_loader
assert "expectedSession: scope.session" in records_loader
assert "preflight.amount_minor == nil ? [] : DealPaymentsService.paymentCycles(" in records_loader
assert "preflight.obligation_id == nil ? [] : DealPaymentsService.history(" in records_loader
work = block(records, "private func loadWorkTitles(")
assert "DealPaymentsService.paymentCycleWork(" in work and "contractVersion: first.contract_version" in work
assert "expectedSession: scope.session" in work
assert "DealPaymentCycleWork.titlesBySequence(work, matching: cycles)" in work
assert "snapshot.workTitles[cycle.installment_sequence]" in records
fence = "guard requestID == request, activeScope == scope, !Task.isCancelled else { return }"
page = block(records_loader, "if let beforeEventID {")
assert "records.nextEventID == beforeEventID" in page
assert page.index("DealPaymentsService.history(") < page.index(fence) < page.index("try records.append(page)")
readback = records_loader[records_loader.index("var records = try DealPaymentRecordsSnapshot("):]
commit = readback[:readback.index("} catch {")]
assert commit.index("while let priorHistoryBoundary") < commit.rindex(fence) < commit.index("snapshot = records")
error = readback[readback.index("} catch {"):]
assert error.index(fence) < error.index("clearDeniedRecords(error)")
denial = block(records, "@MainActor private func clearDeniedRecords(")
assert denial.index("guard DealPaymentAuthContextPolicy.isAccessDenial(") < denial.index("snapshot = nil")
assert "loadedScope = nil" in denial

auth_methods = [block(backend, marker) for marker in ("static var activeRecoveryIdentity:", "static func recoveryIdentity(")]
view_methods = [block(records, marker) for marker in (
    "private struct Scope:", "private var recordScope:", "private var activeScope:",
    "@MainActor private func recheckRecords(", "@MainActor private func load(beforeEventID:",
    "private func loadWorkTitles(", "@MainActor private func clearDeniedRecords(",
)]
compiled_tests = test_path.read_text()
for marker, methods in (
    ("// Insert production payment-record Auth methods.", auth_methods),
    ("// Insert production payment-record view methods.", view_methods),
):
    assert compiled_tests.count(marker) == 1
    compiled_tests = compiled_tests.replace(marker, "\n\n".join(methods))
compiled_path.write_text(compiled_tests)

creator_body = block(creator, "var body: some View {")
creator_workspace = block(creator_body, "else if let workspace = currentWorkspace {")
creator_records = block(creator_workspace, "if CosignBackend.dealPaymentRecordsEnabled, let actorID")
assert "$0.deal_id == dealID && actorMatchesWorkspace" in creator_body
assert "loadedUserID != nil && loadedUserID == actorID" in creator_body
assert "DealPaymentRecordsView(dealID: workspace.deal_id, expectedOwnerID: actorID)" in creator_records
assert '.id("payment-status")' in creator_records
creator_preview = block(creator, "@ViewBuilder private func dealWorkflow(")
assert "DealPaymentStatusView(" in block(creator_preview, "if !CosignBackend.dealPaymentRecordsEnabled")
handoff = block(brand, "struct BrandAcceptedContractHandoffView: View {")
card = block(handoff, "private var currentCard:")
assert "cardWorkspaceID == workspaceID, card?.deal_id == dealID, let ownerID = activeHandoffOwnerID" in card
assert "contractAuthOwnerID == ownerID" in card
brand_status = block(handoff, "private var statusView:")
brand_card = block(brand_status, "if let card = currentCard {")
brand_records = block(brand_card, "if CosignBackend.dealPaymentRecordsEnabled, let actorID = contractAuthOwnerID")
assert "DealPaymentRecordsView(dealID: card.deal_id, expectedOwnerID: actorID)" in brand_records
assert "DealPaymentStatusView(" not in brand_status
brand_draft_editor = block(brand, "private struct BrandContractDraftEditor: View {")
draft_records = block(brand_draft_editor, "if CosignBackend.dealPaymentRecordsEnabled, let expectedActorID,")
assert "brandContractsActiveOwnerID() == expectedActorID" in draft_records
assert "DealPaymentRecordsView(dealID: card.deal_id, expectedOwnerID: expectedActorID)" in draft_records
assert brand_draft_editor.count("DealPaymentRecordsView(") == 1
for payment_control in ("DealPaymentStatusView(", "DealPaymentsService.", "StripeTest", "PaymentSheet("):
    assert payment_control not in brand_draft_editor

panel = block(view, "private var paymentHistorySection: some View {")
loader = block(view, "@MainActor private func loadPaymentHistory(")
assert 'if details.obligation_id != nil' in view
assert "event.event_type.title" in panel
assert "Occurred \\(historyDate(event.occurred_at))" in panel
assert "Recorded \\(historyDate(event.recorded_at))" in panel
assert "Load earlier updates" in panel and "Retry payment history" in panel
retry_button = panel[panel.index('Button("Retry payment history")'):panel.index('.accessibilityIdentifier("deal.payment.history-retry")')]
assert '.frame(minWidth: 44, minHeight: 44)' in retry_button and '.contentShape(Rectangle())' in retry_button
refresh_button = panel[panel.index('Button("Refresh history")'):panel.index('.accessibilityIdentifier("deal.payment.history-refresh")')]
assert '.frame(minWidth: 44, minHeight: 44)' in refresh_button and '.contentShape(Rectangle())' in refresh_button
assert "authenticatedOwnerMatches(requestedOwnerID)" in loader
assert "currentOwnerID == requestedOwnerID" in loader
assert "isCurrentHistory(" in loader
for private_field in ("actor_user_id", "provider_event_id", "payload_sha256", "request_id"):
    assert private_field not in block(service, "struct DealPaymentHistoryEvent:")
    assert private_field not in panel

print("Native payment history is bounded, owner-fenced, paginated, and displays only safe event labels and times.")
print("Creator and Brand records are pinned to the selected deal and exact Auth session, with read-only requests and stale-response fences.")
PY

xcrun swiftc \
  "$repo_root/ios/Cosign/Sources/PaymentLifecycle.swift" \
  "$repo_root/ios/Cosign/Sources/SupabaseBackendHostPolicy.swift" \
  "$test_dir/ExtractedModels.swift" \
  "$test_dir/CompiledTests.swift" \
  -o "$test_dir/payment-event-history-tests"
"$test_dir/payment-event-history-tests"
