#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
contracts="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
lifecycle="$repo_root/ios/Cosign/Sources/DealContractLifecycleView.swift"
service="$repo_root/ios/Cosign/Sources/DealContractLifecycleService.swift"

swiftc -frontend -parse "$contracts" "$lifecycle" "$service"
python3 - "$contracts" "$service" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()
list_view = source[:source.index("struct BrandAcceptedContractHandoffView: View")]
draft_editor = source[source.index("private struct BrandContractDraftEditor: View {"):
                      source.index("private struct BrandContractTemplateEditorSelection: Identifiable")]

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

reload_card = block(list_view, "private func reloadCard(_ dealID: UUID) async")
assert "while !refreshedContracts.contains(where: { $0.deal_id == dealID })," in reload_card, \
    "Draft recovery must find deals opened from later list pages."
assert "let currentCursor = nextCursor {" in reload_card and \
       "workspaceID: requestedWorkspaceID, expectedActorID: ownerID," in reload_card and \
       "before: currentCursor" in reload_card, \
    "Follow the existing owner-scoped contract cursor until the draft is found."
next_page = reload_card.index("let nextPage = try await BrandContractsService.list")
assert reload_card.index("acceptsListResponse(", next_page) > next_page, \
    "Do not let a stale page response alter the current contract list."
assert "let visibleCard = refreshedContracts.first { $0.deal_id == dealID }" in reload_card
assert "if visibleCard == nil { clearAgreementAfterAccessLoss(dealID) }" in reload_card
assert "return visibleCard" in reload_card

start = source.index("    private var sendAvailabilityMessage: String? {")
end = source.index("    private func termRow(", start)
availability = source[start:end]

pending = availability.index("if pendingAttempt != nil")
unsaved = availability.index("if hasUnsavedDraftTerms")
server_blocker = availability.index("if !lifecycleStatus.can_send")
assert pending < unsaved < server_blocker, \
    "Explain local pending/unsaved edits before the server's draft-incomplete response."
assert "let legalApprovalRequired = lifecycleStatus.blocker_code == \"legal_approval_required\"" in availability, \
    "Keep the legal approval gate explicit in the blocked-send explanation."
assert "Counsel must approve the contract template and signing policy before this draft can be sent." in source, \
    "Explain who must approve the template and signing policy before sending."
assert '"\\(saveMessage) \\(counselApprovalMessage)"' in availability, \
    "When unsaved edits and counsel approval both block sending, explain both."
assert "Choose a payment schedule and save the draft before sending." in availability, \
    "An unsaved schedule must be distinguished from an incomplete saved contract."
assert "The saved agreement terms are incomplete." in availability, \
    "Do not tell the Brand to choose a schedule when one is already present."
assert ".accessibilityHint(lifecycleLoading" in source and \
       "sendAvailabilityMessage ?? \"Records your signature and sends this exact agreement for Creator review.\"" in source, \
    "Expose the current blocking reason through the send control's accessibility hint."
for identifier in (
    'brand.contract.signature', 'brand.contract.consent',
    'brand.contract.send-availability',
):
    assert f'.accessibilityIdentifier("{identifier}")' in source, \
        f"Keep the Brand signature/send gate accessible and queryable: {identifier}."
review = block(draft_editor, "private var currentBrandSignatureReview")
review_policy = block(service, "struct DealContractSignatureReview")
assert "status.contract_state == .draftGenerated && status.can_send" in review_policy and \
       "status.contract_version == baseVersion" in review and \
       "DealContractSignatureReview(brandDraft: status)" in review, \
    "Preserve server authorization and current-version gates for sending."
assert "status.signing_policy_version" in review_policy and "status.terms_sha256" in review_policy, \
    "Keep the server signing-policy version and terms hash required before sending."
send = block(draft_editor, "private func sendContract(")
assert "currentBrandSignatureReview == review" in send and \
       "contractVersion: review.contractVersion" in send and "expectedVersion: pending.contractVersion" in send and \
       "policyVersion: review.policyVersion" in send and "policyVersion: pending.policyVersion" in send and \
       "termsSHA256: review.termsSHA256" in send and "termsSHA256: pending.termsSHA256" in send, \
    "Send must continue to use the exact server-checked version, policy, and terms hash."
for visible_status in (
    "Private draft · unsent", "Sent to Creator", "Creator reviewed · unsigned",
    "Signed", "History · replaced", "History · withdrawn", "History · voided", "History · archived",
):
    assert visible_status in source, f"Missing clear agreement state: {visible_status}"
list_titles = source[source.index("    var brandListTitle: String {"):source.index("    var brandDisplayTitle: String {")]
for list_status in (
    "Unsent draft", "Awaiting Creator review", "Awaiting Creator signature",
    "In discussion", "Replaced", "Withdrawn", "Signed", "Voided", "Archived",
):
    assert f'"{list_status}"' in list_titles, \
        f"Missing concise Brand contracts list status: {list_status}"
assert 'Text("Review draft")' in source, \
    "Keep the unsent draft's next safe action explicit and concise."
assert "Historical version." in source and "This version is unsigned and read-only." in source, \
    "Make historical and unsigned states understandable to VoiceOver users."
assert "Showing the last loaded statuses. They may be out of date." in source and \
       "Reloads accepted contracts and their latest agreement statuses." in source, \
    "Explain stale list data and provide an accessible retry action."
assert ".refreshable { await refresh() }" in source, \
    "Allow the Brand to refresh accepted work when contract statuses may be stale."
retry_status = draft_editor.split('Button("Retry status check")', 1)[1].split(
    '@MainActor private func refreshLifecycleStatus()', 1
)[0]
assert ".frame(minHeight: 44" in retry_status, \
    "The contract editor’s status-recovery action must meet the 44 pt hit-area minimum."

print("Brand contract blocked-send checks passed.")
PY
