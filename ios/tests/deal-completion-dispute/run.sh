#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-completion-dispute.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

service_source="$repo_root/ios/Cosign/Sources/DealCompletionDisputesService.swift"
view_source="$repo_root/ios/Cosign/Sources/DealCompletionDisputeViews.swift"
stage_source="$repo_root/ios/Cosign/Sources/CreatorDealsService.swift"
policy_source="$test_dir/DealCompletionDisputeFilingPolicy.swift"
participant_source="$test_dir/ParticipantDisputeStore.swift"
participant_fixture="$test_dir/ParticipantCompletionDisputeRecoveryTests.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$service_source" "$view_source"

{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum DealCompletionDisputeStatus:/,/^}/p' "$service_source"
    sed -n '/^enum DealCompletionDisputeReason:/,/^}/p' "$service_source"
    sed -n '/^struct DealCompletionDispute: Decodable, Identifiable, Equatable, Sendable {/,/^}/p' "$service_source"
    sed -n '/^struct DealCompletionDisputeResponseAttempt: Codable, Equatable, Sendable {/,/^}/p' "$service_source"
    sed -n '/^enum DealCompletionDisputeResponseResultPolicy {/,/^}/p' "$service_source"
    sed -n '/^enum DealCompletionDisputeFilingPolicy {/,/^}/p' "$view_source"
} > "$policy_source"

python3 - "$view_source" "$service_source" \
    "$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift" \
    "$repo_root/ios/Cosign/Sources/BrandContractsView.swift" \
    "$repo_root/ios/Cosign/Sources/InAppNotificationsView.swift" \
    "$repo_root/ios/Cosign/Sources/StaffWorkspaceSwitchView.swift" \
    "$repo_root/ios/Cosign/Sources/StaffDealCompletionDisputesView.swift" <<'PY'
from pathlib import Path
import sys

source, service, creator_path, brand_path, notifications_path, staff_switch_path, staff_view_path = map(
    Path, sys.argv[1:]
)
source = source.read_text()
service = service.read_text()
creator = creator_path.read_text()
brand = brand_path.read_text()
notifications = notifications_path.read_text()
staff_switch = staff_switch_path.read_text()
staff_view = staff_view_path.read_text()

def declaration(text, marker):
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

assert "DealCompletionDisputeFilingPolicy.buttonTitle(" in source, \
    "The panel must derive its filing label from the tested case-state policy"
assert "isStatusLoaded: !isLoading && !didFail" in source, \
    "The filing action must stay hidden until the case status is confirmed"
assert "hasPendingAttempt: pendingAttempt != nil" in source, \
    "An uncertain saved filing must expose its retry instead of a second action"
assert "DealCompletionDisputeFilingPolicy.canFile(" in source, \
    "The panel must use the tested filing eligibility policy"
assert "if isFilingStage, let filingButtonTitle" in source and \
    'notificationID == nil && role == .brand && stage == .creatorMarkedComplete' in source, \
    "Only the current Brand deal review can expose a filing action"
panel = declaration(source, "struct DealCompletionDisputePanel: View")
start = declaration(panel, "private func start(_ attempt: DealCompletionDisputeAttempt)")
assert start.index("DealCompletionDisputeAttemptStore.save(attempt, userID: session.ownerID, backendURL: backendURL)") < \
    start.index("await perform(saved, checkingReceipt: false)"), \
    "Save the exact owner/backend request before its first submission"
load = declaration(panel, "private func load(preservingFeedback:")
assert "userID: session.ownerID, dealID: dealID, backendURL: backendURL" in load
assert "DealCompletionDisputeAttemptStore.load(" in load
assert load.index("mayReadSaved($0.attempt)") < load.index("DealCompletionDisputesService.receipt("), \
    "Restore the scoped request and check its exact receipt without submitting"
assert "DealCompletionDisputesService.file(" not in load and "DealCompletionDisputesService.respond(" not in load
may_read = declaration(panel, "private func mayReadSaved(")
assert "role == .brand && notificationID == nil" in may_read
assert "role == .creator && (notificationID == nil || response.disputeID == dispute?.id)" in may_read
assert "await perform(pendingAttempt)" in panel and '"Check saved request"' in panel
assert "DealCompletionWorkspaceView.isRelevant" in declaration(panel, "private var isRelevant: Bool"), \
    "The completion workroom must still load receipts after the deal stage changes"
reader = declaration(service, "static func load(\n        dealID: UUID")
assert 'if let notificationID' in reader and \
    '.rpc("get_my_notified_deal_completion_dispute"' in reader and \
    'p_deal_id: dealID, p_notification_id: notificationID' in reader and \
    reader.count('try verifyOwner(context)') == 2, \
    "Notice case reads must use the deal and notification IDs with the active session"
assert "p_request_id: attempt.requestID" in service, \
    "A response retry must preserve its server idempotency key"

receipt = declaration(service, "static func receipt(")
rpc = receipt.index('.rpc("get_my_deal_completion_dispute_receipt"')
assert "expectedSession: expectedSession" in receipt[:rpc] and "try verifyOwner(context)" in receipt[:rpc]
assert "p_deal_id: attempt.dealID, p_operation: attempt.operation, p_request_id: attempt.requestID" in receipt
assert receipt.count("try verifyOwner(context)") == 3 and 'error.code == "PGRST202"' in receipt
assert "rows.count == 1, let receipt = rows.first, receipt.matches(attempt)" in receipt
owner_check = declaration(service, "private static func verifyOwner(")
assert "try Task.checkCancellation()" in owner_check
assert "context.authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity) == context.sessionIdentity" in owner_check

availability = service[service.index("enum DealCompletionDisputeAvailability {"):service.index(
    "struct DealCompletionDisputeFileAttempt"
)]
assert '"COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW") as? String == "YES"' in availability
assert "!CosignBackend.isProduction" in availability
assert "CosignBackend.isProduction ? CosignBackend.dealCompletionEnabled : previewReady" in availability
staff_release = declaration(availability, "static var staffReleaseReady: Bool")
assert "CosignBackend.staffWorkspaceSwitchEnabled && CosignBackend.dealCompletionEnabled" in staff_release
assert "static var staffReady: Bool { staffReleaseReady || previewReady }" in availability

# The Production participant entry point adds only the completion workflow.
# The separate payment status panel and review controls stay out of Release.
creator_body = declaration(creator, "var body: some View")
production_start = creator_body.index("if CosignBackend.isProduction {")
production_end = creator_body.index("} else {\n                                dealWorkflow", production_start)
creator_production = creator_body[production_start:production_end]
assert "if DealCompletionDisputeAvailability.participantReady, let actorID" in creator_body
assert "DealCompletionWorkspaceView(" in creator_body
assert "DealPaymentStatusView(" not in creator_production
assert "DealReviewView(" not in creator_production
assert "dealWorkflow(" not in creator_production

completion_workspace = declaration(source, "struct DealCompletionWorkspaceView: View")
assert "if DealCompletionDisputeAvailability.participantReady" in completion_workspace
assert "DealPaymentStatusView(" not in completion_workspace

brand_completion_section = declaration(brand, "if DealCompletionDisputeAvailability.participantReady,")
assert "contractAuthOwnerID" in brand_completion_section
assert "activeHandoffOwnerID == actorID" in brand_completion_section
assert "stage.map(DealCompletionWorkspaceView.isRelevant) ?? true" in brand_completion_section
assert "DealCompletionWorkspaceView(" in brand_completion_section
assert "dealID: dealID, workspaceID: workspaceID, expectedOwnerID: actorID" in brand_completion_section

brand_dispute_start = notifications.index("case .brandCompletionDispute(let dealID, let workspaceID, let notificationID):")
brand_dispute_end = notifications.index("case .creatorCompletionApproved(let target):", brand_dispute_start)
brand_dispute_route = notifications[brand_dispute_start:brand_dispute_end]
assert "completionReviewDestination(dealID: dealID, notificationID: notificationID, role: .brand)" in brand_dispute_route
completion_destination = declaration(
    notifications, "private func completionReviewDestination<DealDestination: View>("
)
assert "if role == .creator || !CosignBackend.isProduction" in completion_destination
production_brand_link_gate = completion_destination[
    completion_destination.index("if role == .creator || !CosignBackend.isProduction"):]
assert "NavigationLink {\n                        deal()" in production_brand_link_gate
assert production_brand_link_gate.count("deal()") == 1, \
    "The payment-status fallback passed for Brand notices must only be invoked from the non-Production-gated link."

staff_release_casework = declaration(staff_switch, "struct StaffReleaseCaseworkView: View")
staff_preview_switch = declaration(staff_switch, "struct StaffWorkspaceSwitchView: View")
assert "StaffDealCompletionDisputesView(" in declaration(
    staff_release_casework, "if DealCompletionDisputeAvailability.staffReleaseReady {"
)
assert "if DealCompletionDisputeAvailability.previewReady {" in staff_preview_switch
assert "guard DealCompletionDisputeAvailability.staffReady else" in staff_view
assert "DealCompletionDisputeAvailability.participantReady" not in staff_switch
assert "DealCompletionDisputeAvailability.participantReady" not in staff_view
PY

python3 - "$service_source" <<'PY'
from pathlib import Path
import sys

service = Path(sys.argv[1]).read_text()
assert "DealCompletionDisputeResponseResultPolicy.accepts(" in service, \
    "The Creator response RPC must validate the exact SQL result shape"
PY

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" \
    "$repo_root/ios/tests/deal-completion-dispute/DealCompletionDisputeFilingPolicyTests.swift" \
    -o "$test_dir/deal-completion-dispute-tests"
"$test_dir/deal-completion-dispute-tests"

{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum CosignDealStage:/,/^}/p' "$stage_source"
    sed -n '/^struct DealCompletionDisputeFileAttempt:/,/^}/p' "$service_source"
    sed -n '/^enum DealCompletionDisputeAttempt:/,/^}/p' "$service_source"
    sed -n '/^struct DealCompletionDisputeReceipt:/,/^}/p' "$service_source"
    sed -n '/^struct SavedDealCompletionDisputeAttempt:/,/^}/p' "$service_source"
    sed -n '/^enum DealCompletionDisputeAttemptStoreError:/,/^}/p' "$service_source"
    sed -n '/^@MainActor enum DealCompletionDisputeAttemptStore {/,/^}/p' "$service_source"
} > "$participant_source"
{
    awk '/^struct PostgrestError:/ { exit } { print }' \
        "$repo_root/ios/tests/deal-completion-dispute/StaffCompletionDisputeRecoveryTests.swift"
    cat "$repo_root/ios/tests/deal-completion-dispute/ParticipantCompletionDisputeRecoveryTests.swift"
} > "$participant_fixture"
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$policy_source" "$participant_source" "$participant_fixture" \
    -o "$test_dir/participant-dispute-recovery-tests"
"$test_dir/participant-dispute-recovery-tests"
