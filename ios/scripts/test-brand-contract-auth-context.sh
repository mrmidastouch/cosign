#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"
view="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
billing="$repo_root/ios/Cosign/Sources/BrandBillingView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-contract-auth.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
} > "$test_dir/BrandContractAuthContextPolicy.swift"

python3 - "$service" "$view" "$test_dir/BrandContractAuthContextPolicy.swift" <<'PY'
from pathlib import Path
import sys

service_path, view_path, policy_path = map(Path, sys.argv[1:])
service = service_path.read_text()
view = view_path.read_text()

def declaration(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

policy_path.write_text(
    "import Foundation\n\n" +
    declaration(service, "enum BrandContractAuthContextPolicy {") + "\n\n" +
    declaration(service, "enum BrandContractAccessLoss: Equatable {") + "\n\n" +
    declaration(service, "enum BrandContractHandoffResponsePolicy {") + "\n\n" +
    declaration(service, "enum BrandContractRealtimeRefreshPolicy {") + "\n"
)

for required in (
    '.task(id: realtimeTaskKey) { await refreshWhileActive() }',
    'InAppNotificationRealtimeContract.topic(for: ownerID)',
    'event: InAppNotificationRealtimeContract.event',
    'try await channel.subscribeWithError()',
    'if !hasOpenDraftEditor { await refresh() }\n\n                    for await _ in updates',
    'scheduleRealtimeRefresh()',
    'waitForRealtimeRetry()',
    'fallbackTask = Task { @MainActor in',
    'nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds',
    'await acceptsListResponse(',
    'contractListOwnerID = nil',
    'realtimeConnectionGeneration += 1',
    'contractAuthOwnerID == ownerID',
):
    assert required in view, f"Missing Brand contracts live-refresh behavior: {required}"

print("Brand contract private invalidation, foreground/reconnect refresh, and stale-response wiring checks passed.")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/BrandContractAuthContextPolicy.swift" \
  "$repo_root/ios/Cosign/Tests/BrandContractAuthContextPolicyTests.swift" \
  -o "$test_dir/brand-contract-refresh-policy-tests"
"$test_dir/brand-contract-refresh-policy-tests"

"$swift_compiler" -frontend -parse "$service" "$view"
python3 - "$view" "$billing" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
billing = Path(sys.argv[2]).read_text()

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

assert source.count(".task { await watchAuthChanges() }") == 2, \
    "The contracts list and exact-deal handoff must both observe account changes."
assert ".id(contractIdentityRevision)" in source, \
    "Recreate the template library on identity changes to discard cached templates and editor retries."

library_view = block(source, "struct BrandContractsView: View {")
library_body = block(library_view, "var body: some View {")
disabled_release = block(library_body, "if CosignBackend.isProduction && !CosignBackend.dealAgreementsEnabled {")
assert 'ContentUnavailableView("Contracts unavailable"' in disabled_release
assert "contractLibrary" in library_body and "contractLibrary" not in disabled_release
assert ".task" not in library_body and ".refreshable" not in library_body
library_content = block(library_view, "private var contractLibrary: some View {")
assert ".task(id: realtimeTaskKey) { await refreshWhileActive() }" in library_content
billing_branch = block(library_content, "if let billingSurface, let contractAuthOwnerID {")
assert "BrandBillingView(" in billing_branch
assert library_content.count("BrandBillingView(") == 1
assert "billingSurface == nil ? 18 : 0" in library_content
assert billing_branch.index("guard brandContractsActiveOwnerID() == contractAuthOwnerID") < \
       billing_branch.index("billingScope = BrandBillingScope(")
assert "scope.workspaceID == workspaceID, scope.ownerID == contractAuthOwnerID" in billing_branch
billing_gate = block(billing, "static var previewReady: Bool {")
assert '!CosignBackend.isProduction && flag("COSIGN_ENABLE_BRAND_BILLING_PREVIEW")' in billing_gate
assert '&& flag("COSIGN_ENABLE_BRAND_DESK_PREVIEW")' in billing_gate

list_owner = block(library_view, "private var currentListOwnerID: UUID? {")
assert "loadedWorkspaceID == workspaceID" in list_owner
assert "brandContractsActiveOwnerID() == ownerID" in list_owner
visible_content = block(library_view, "var content: some View {")
assert "let hasVisibleContracts = currentListOwnerID != nil && !contracts.isEmpty" in visible_content
assert "else if !hasVisibleContracts" in visible_content and "else {\n            acceptedWorkList" in visible_content
assert "templateDraftPicker(templateToApply)" in block(library_content, "if let templateToApply, currentListOwnerID != nil {")
agreement_row = block(library_view, "private func contractRow(")
assert "openAgreementButton(contract)" in block(agreement_row, "else if let ownerID = currentListOwnerID {")
open_agreement = block(library_view, "private func openAgreementButton(")
assert "guard let ownerID = currentListOwnerID else { return }" in open_agreement
assert "OpenAgreement(dealID: contract.deal_id, workspaceID: workspaceID, ownerID: ownerID)" in open_agreement
agreement_sheet = block(library_content, ".sheet(item: $openAgreement)")
assert "if agreement.workspaceID == workspaceID, agreement.ownerID == currentListOwnerID" in agreement_sheet
assert "dealID: agreement.dealID, workspaceID: agreement.workspaceID" in agreement_sheet
assert "expectedOwnerID: agreement.ownerID" in agreement_sheet
draft_presentation = library_content[library_content.index(".sheet(item: $editingCard") :]
draft_owner = block(draft_presentation, "if let ownerID = currentListOwnerID {")
assert "BrandContractDraftEditor(" in draft_owner and "expectedActorID: ownerID" in draft_owner
assert "workspaceID: workspaceID, dealID: card.deal_id, ownerID: ownerID" in draft_owner
assert "guard currentListOwnerID == ownerID, editingCard?.deal_id == card.deal_id else { return }" in draft_owner
workspace_switch = block(library_view, "if loadedWorkspaceID != workspaceID {")
assert "openAgreement = nil" in workspace_switch
assert "billingScope = nil" in workspace_switch

list_reset = block(source, "@MainActor private func resetForIdentityChange()")
workspace_denial = block(source, "@MainActor private func clearContractsAfterAccessDenial()")
private_cleanup = block(source, "@MainActor private func clearPrivateContracts()")
for field in (
    "contracts = []", "cursor = nil", "loadedWorkspaceID = nil",
    "editingCard = nil", "openAgreement = nil", "templateDraft = nil", "templateToApply = nil",
    "billingScope = nil", "handledInitialDealID = nil",
    "contractIdentityRevision += 1",
):
    assert field in private_cleanup, f"Brand contract access changes must clear {field}."
for reset in (list_reset, workspace_denial):
    assert "generation += 1" in reset and "clearPrivateContracts()" in reset
assert "realtimeConnectionGeneration += 1" not in workspace_denial, \
    "A denied membership read must not spin up immediate repeated requests."

monitor = block(source, "@MainActor private func monitorBrandContractAccess(")
assert "BrandContractsService.get(" in monitor and "expectedActorID: ownerID" in monitor
assert "guard !Task.isCancelled, brandContractsActiveOwnerID() == ownerID" in monitor
assert "onLoss(.agreement)" in monitor and "BrandContractAccessLoss.fromReadDenial(" in monitor
assert "InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds" in monitor
assert source.count("await monitorBrandContractAccess(") == 2, \
    "Keep both an open list editor and an exact accepted-deal handoff current."
agreement_loss = block(source, "@MainActor private func clearAgreementAfterAccessLoss(")
assert "contracts.removeAll { $0.deal_id == dealID }" in agreement_loss
assert "generation += 1" in agreement_loss and "editingCard = nil" in agreement_loss
assert "if visibleCard == nil { clearAgreementAfterAccessLoss(dealID) }" in source
assert source.count("== .workspace {\n                clearContractsAfterAccessDenial()") == 3, \
    "Denied list, load-more, and draft reload reads must all clear cached workspace data."

reload_card = block(source, "private func reloadCard(_ dealID: UUID)")
assert "guard let ownerID = contractListOwnerID" in reload_card
assert reload_card.count("acceptsListResponse(") >= 3, \
    "The editor's list refresh and every cursor page must stay tied to the active owner."

handoff = source[source.index("struct BrandAcceptedContractHandoffView:"):
                  source.index("private struct BrandContractDraftEditor:")]
assert "var expectedOwnerID: UUID? = nil" in handoff, "Existing Preview handoffs can still use the active owner."
scope = block(handoff, "private var requestContextID: String {")
for field in ("workspaceID.uuidString", "dealID.uuidString", "expectedOwnerID?.uuidString"):
    assert field in scope
assert ".task(id: requestContextID)" in handoff
active_owner = block(handoff, "private var activeHandoffOwnerID: UUID? {")
assert "let ownerID = brandContractsActiveOwnerID()" in active_owner
assert "expectedOwnerID == nil || expectedOwnerID == ownerID ? ownerID : nil" in active_owner
current_card = block(handoff, "private var currentCard: BrandContractCard? {")
assert "guard cardWorkspaceID == workspaceID, card?.deal_id == dealID, let ownerID = activeHandoffOwnerID" in current_card
assert "contractAuthOwnerID == ownerID else { return nil }" in current_card
handoff_reset = block(handoff, "@MainActor private func resetForIdentityChange()")
assert all(fragment in handoff_reset for fragment in ("loadGeneration += 1", "card = nil", "cardWorkspaceID = nil")), \
    "Invalidate in-flight handoff reads and remove the old owner's accepted-deal card."
handoff_refresh = block(handoff, "@MainActor private func refresh() async")
assert "await acceptsHandoffResponse(" in handoff_refresh, \
    "The exact-deal private draft read must validate owner, deal, workspace, and generation before publishing."
handoff_reload = block(handoff, "@MainActor private func reloadCard(_ requestedDealID: UUID)")
for read in (handoff_refresh, handoff_reload):
    assert read.index("guard let ownerID = activeHandoffOwnerID") < read.index("BrandContractsService.get(")
    assert "workspaceID: requestedWorkspaceID,\n                dealID: requestedDealID,\n                expectedActorID: ownerID" in read
assert handoff_reload.index("guard requestedDealID == dealID") < handoff_reload.index("BrandContractsService.get(")
assert "await acceptsHandoffResponse(" in handoff_reload, \
    "Post-save handoff reloads need the same stale-owner fence as initial reads."
assert "BrandContractAccessLoss.fromReadDenial(" in handoff_reload
assert "hideUnavailableAgreement()" in handoff_reload
editor_lifecycle = block(source, "private func refreshLifecycleStatus()")
assert "(error as? DealContractLifecycleError) == .unavailable" in editor_lifecycle
assert "_ = await onReload(card.deal_id)" in editor_lifecycle, \
    "A known lifecycle read denial must recheck card access before leaving private terms visible."
accepts_handoff = block(handoff, "@MainActor private func acceptsHandoffResponse(")
assert accepts_handoff.count("BrandContractHandoffResponsePolicy.acceptsResponse(") == 2, \
    "Check both the view auth context and the latest authenticated owner before accepting a draft response."
assert "let authenticatedOwnerID = activeHandoffOwnerID" in accepts_handoff
reconcile_handoff = block(handoff, "@MainActor private func reconcileOwnerAfterRejectedResponse(")
assert "let currentOwnerID = activeHandoffOwnerID" in reconcile_handoff
assert "if currentOwnerID == nil {\n            loading = false\n        } else {\n            await refresh()" in reconcile_handoff
handoff_watch = block(handoff, "@MainActor private func watchAuthChanges() async {")
assert "let nextOwnerID = expectedOwnerID == nil || expectedOwnerID == ownerID ? ownerID : nil" in handoff_watch
assert "await reconcileOwnerAfterRejectedResponse(" in handoff_refresh, \
    "A rejected owner response should clear/reload the handoff rather than leave it spinning."
for watcher in (
    source[source.index("@MainActor private func watchAuthChanges()", 0):
           source.index("@MainActor private func resetForIdentityChange()", 0)],
    handoff[handoff.index("@MainActor private func watchAuthChanges()"): 
            handoff.index("@MainActor private func resetForIdentityChange()")],
):
    assert "BrandContractAuthContextPolicy.shouldReset(" in watcher
    assert "resetForIdentityChange()" in watcher and "await refresh()" in watcher
    assert "event == .initialSession" in watcher, \
        "Close the owner-read/listener attachment race before accepting cached data."

print("Brand contract identity clearing and retry invalidation checks passed.")
PY
