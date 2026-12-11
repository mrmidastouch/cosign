#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
contracts="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
service="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"

swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -frontend -parse "$contracts" "$service"

python3 - "$contracts" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
start = source.index("struct BrandAcceptedContractHandoffView: View")
end = source.index("private struct BrandContractDraftEditor: View", start)
handoff = source[start:end]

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

status_view = block(handoff, "private var statusView: some View")
status_message = block(handoff, "private func currentDealStatusMessage(")
agreement_gate = block(handoff, "private var agreementToolsReady: Bool")
refresh = block(handoff, "@MainActor private func refresh() async")
reload_card = block(handoff, "@MainActor private func reloadCard(")
current_card = block(handoff, "private var currentCard: BrandContractCard?")
draft_route = block(handoff, "if let card = currentCard, card.isEditableDraft, agreementToolsReady")
assert "BrandContractDraftEditor(" in draft_route
assert "workspaceID: workspaceID" in draft_route and "card: card" in draft_route
assert "expectedActorID: contractAuthOwnerID" in draft_route
assert "if let card = currentCard" in status_view
assert "card.contract_state.brandDisplayTitle" in status_view, \
    "When the accepted deal advances, show its current signed/unsigned agreement status."
assert 'accessibilityIdentifier("brand.accepted-handoff.contract-status")' in status_view
assert "currentDealStatusMessage(for: card)" in status_view
assert "!CosignBackend.isProduction || CosignBackend.dealAgreementsEnabled" in agreement_gate, \
    "Keep the established Preview draft path while requiring the dedicated Release gate in Production."
assert "if agreementToolsReady, let actorID = contractAuthOwnerID" in status_view
assert "if card.hasSignedCopy" in status_view
assert "SignedDealContractCopyView(" in status_view
assert "dealID: card.deal_id, expectedVersion: card.contract_version" in status_view
assert "expectedOwnerID: actorID" in status_view
assert "DealPaymentStatusView(" not in status_view and "DealReviewView(" not in status_view, \
    "The agreement capability should not mount payment or review controls in the accepted handoff."
assert 'if CosignBackend.dealPaymentRecordsEnabled, let actorID = contractAuthOwnerID' in status_view
assert 'DealPaymentRecordsView(dealID: card.deal_id, expectedOwnerID: actorID)' in status_view
assert "DealContractLifecycleView(" not in status_view, \
    "Brand accepted-deal status should expose its exact saved agreement copy without mounting Creator lifecycle actions."
assert "card.deal_stage.paymentDisclosure" in status_message, \
    "Payment state must use the server-stage disclosure, never imply Cosign transferred funds."
for message in (
    '"No signed agreement is active."',
    '"The agreement is signed. The Creator hasn’t started work yet."',
    '"The agreement is signed. Work is in progress."',
    '"Submitted work is waiting for Brand review."',
    '"Delivery review is in progress."',
    '"Work approved. The Brand can record the signed payment obligation next. Payment status shows whether checkout is available; keep payment in Cosign."',
    '"Payment is due under the signed terms. Check Payment status for checkout eligibility; keep payment in Cosign."',
    '"Payment is marked in progress. Cosign cannot verify the transfer."',
    '"Deal complete. Cosign does not verify whether the campaign payment was transferred."',
    '"This deal is archived."',
):
    assert message in status_message, f"Missing handoff state detail: {message}"
assert '"Refresh Contracts to see the current deal status."' not in handoff, \
    "Do not instruct the Brand to refresh a different screen after the current state was fetched."
assert '"Draft terms couldn’t load"' in status_view
assert '"Reload deal status"' in status_view
handoff_compact = " ".join(handoff.split())
assert 'CosignBackend.isProduction || currentCard?.isEditableDraft == false ? "Deal status" : "Draft terms"' in handoff_compact
assert "BrandContractsService.get(" in refresh
assert "workspaceID: requestedWorkspaceID" in refresh and "dealID: requestedDealID" in refresh
assert "expectedActorID: ownerID" in refresh
assert "@State private var cardWorkspaceID: UUID?" in handoff
assert "guard cardWorkspaceID == workspaceID, card?.deal_id == dealID, let ownerID = activeHandoffOwnerID" in current_card
assert "@State private var loadGeneration = 0" in handoff, \
    "Scope async handoff reads so a late response cannot replace another deal's draft."
assert "private var requestContextID: String" in handoff and \
       "private var currentCard: BrandContractCard?" in handoff
assert "contractAuthOwnerID == ownerID else { return nil }" in current_card and \
       "if let card = currentCard, card.isEditableDraft" in handoff, \
    "Never render a previous deal's draft after the sheet is reused for a new deal."
assert "loadGeneration += 1" in refresh and "var request = loadGeneration" in refresh, \
    "The exact-deal read must keep a generation token that can follow an authenticated owner reset."
assert "let requestedDealID = dealID" in refresh and \
       "let requestedWorkspaceID = workspaceID" in refresh
assert refresh.index("card = nil") < refresh.index("BrandContractsService.get") and \
       refresh.index("cardWorkspaceID = nil") < refresh.index("BrandContractsService.get"), \
    "Clear the prior deal while the newly requested deal is loading."
assert "request == loadGeneration" in refresh and \
       "requestedDealID == dealID" in refresh and \
       "requestedWorkspaceID == workspaceID" in refresh, \
    "Ignore stale success and failure responses after the route changes."
assert "var request = loadGeneration" in reload_card and \
       "request == loadGeneration" in reload_card and \
       "requestedDealID == dealID" in reload_card and \
       "requestedWorkspaceID == workspaceID" in reload_card, \
    "Keep draft reloads bound to the currently requested deal and workspace."
for read in (refresh, reload_card):
    assert read.index("guard await acceptsHandoffResponse(") < read.index("cardWorkspaceID = requestedWorkspaceID"), \
        "Only bind the workspace after confirming the current route, owner, and generation."
    assert read.index("cardWorkspaceID = requestedWorkspaceID") < read.index("card = found")
for reset_marker in ("@MainActor private func resetForIdentityChange()", "@MainActor private func hideUnavailableAgreement()"):
    reset = block(handoff, reset_marker)
    assert "loadGeneration += 1" in reset and "card = nil" in reset and "cardWorkspaceID = nil" in reset, \
        "Identity changes and access loss must clear both the card and its loaded workspace."

print("Brand accepted deal handoff status checks passed.")
PY
