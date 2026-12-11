#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"
view="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-contract-pagination.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum BrandContractPageRules {/,/^}/p' "$service"
  sed -n '/^enum BrandContractCardLookupRules {/,/^}/p' "$service"
  sed -n '/^enum BrandContractRealtimeRefreshPolicy {/,/^}/p' "$service"
} > "$test_dir/BrandContractPageRules.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/BrandContractPageRules.swift" \
  "$repo_root/ios/Cosign/Tests/BrandContractPageRulesTests.swift" \
  -o "$test_dir/brand-contract-page-rules-tests"
"$test_dir/brand-contract-page-rules-tests"

"$swift_compiler" -frontend -parse "$service" "$view"
python3 - "$service" "$view" <<'PY'
from pathlib import Path
import sys

service = Path(sys.argv[1]).read_text()
view = Path(sys.argv[2]).read_text()
start = service.index("    static func list(\n        workspaceID: UUID,\n        expectedActorID: UUID,\n        before: BrandContractCursor?")
end = service.index("    static func saveDraft(", start)
listing = service[start:end]
assert "let rowsAreOrdered = zip(rows, rows.dropFirst())" in listing
assert "Set(rows.map(\\.deal_id)).count == rows.count" in listing
assert "BrandContractPageRules.precedesCursor(" in listing
assert "}), rowsAreOrdered else { throw BrandContractsError.mismatchedResult }" in listing
lookup_start = service.index("    static func get(\n        workspaceID: UUID, dealID: UUID, expectedActorID: UUID")
lookup_end = service.index("    private static func isValidCard(", lookup_start)
lookup = service[lookup_start:lookup_end]
assert '"get_brand_contract_card"' in lookup
assert "BrandContractCardLookupRules.accepts(" in lookup
handoff_start = view.index("struct BrandAcceptedContractHandoffView:")
handoff_end = view.index("private func currentDealStatusMessage", handoff_start)
handoff = view[handoff_start:handoff_end]
assert handoff.count("BrandContractsService.get(") == 2, \
    "Initial handoff and draft reload must resolve the requested deal directly."
assert "BrandContractsService.list(workspaceID: requestedWorkspaceID, limit: 49)" not in handoff
assert "while let currentCursor = nextCursor" in view
assert "if loadedContracts.contains(where: { $0.deal_id == initialDealID })" in view
assert "while !refreshedContracts.contains(where: { $0.deal_id == dealID })" in view
assert "@Environment(\\.scenePhase) private var scenePhase" in view
assert ".task(id: realtimeTaskKey) { await refreshWhileActive() }" in view
assert "BrandContractRealtimeRefreshPolicy.shouldListen(" in view
assert "hasOpenDraftEditor: hasOpenDraftEditor" in view
contract_row_start = view.index("    private func contractRow(_ contract: BrandContractCard)")
metadata_start = view.index("    private func contractRowMetadata(_ contract: BrandContractCard)", contract_row_start)
type_label_start = view.index("    private func contractCampaignTypeLabel(_ contract: BrandContractCard)", metadata_start)
status_badge_start = view.index("    private func contractStatusBadge(_ contract: BrandContractCard)", type_label_start)
signed_summary_start = view.index("    private struct SignedWorkSummary", status_badge_start)
contract_row = view[contract_row_start:metadata_start]
metadata = view[metadata_start:signed_summary_start]
assert "contractRowMetadata(contract)" in contract_row, \
    "Contract cards must render their metadata through the adaptive layout."
assert "if dynamicTypeSize.isAccessibilitySize" in metadata and \
       "VStack(alignment: .leading, spacing: 6)" in metadata and \
       "HStack(spacing: 8)" in metadata, \
    "Contract type and status must stack at accessibility sizes while retaining the standard horizontal row."
assert ".lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)" in metadata and \
       ".fixedSize(horizontal: false, vertical: true)" in metadata, \
    "Agreement status must expand vertically instead of truncating at accessibility sizes."
assert '.accessibilityElement(children: .ignore)' in metadata and \
       '.accessibilityLabel("Agreement status")' in metadata and \
       '.accessibilityValue(contract.contract_state.brandDisplayTitle)' in metadata and \
       '.accessibilityHint(contract.contract_state.brandAccessibilityHint)' in metadata and \
       '.accessibilityHidden(true)' in metadata, \
       "The status badge must retain its single VoiceOver label/value/hint and hide the decorative dot."
print("Brand contract pagination validation wiring checks passed.")
PY
