#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
source_file="$repo_root/ios/Cosign/Sources/CampaignSnapshotService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-snapshot.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
  printf '%s\n' 'import Foundation'
  sed -n '/^enum CampaignSnapshotIntegrityRules {/,/^}/p' "$source_file"
  sed -n '/^struct CampaignFinancialTerms:/,/^}/p' "$source_file"
  sed -n '/^enum CampaignSnapshotServiceError:/,/^}/p' "$source_file"
} > "$test_dir/CampaignSnapshotIntegrityRules.swift"

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CampaignSnapshotIntegrityRules.swift" \
  "$repo_root/ios/tests/campaign-snapshot-integrity/main.swift" \
  -o "$test_dir/campaign-snapshot-tests"
"$test_dir/campaign-snapshot-tests"

python3 - "$source_file" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
load = source[source.index("private static func load("):source.index("\n    }\n}", source.index("private static func load("))]
assert "CampaignSnapshotIntegrityRules.matches(" in load
assert "CampaignSnapshotIntegrityRules.hasUniquePositivePositions(" in load
assert "version.kind.rawValue" in load and "campaign.kind.rawValue" in load
assert "version.campaign_id" in load and "returnedVersion: version.version" in load
assert "campaignRecordID: campaign.id" in load
assert 'editorWorkspaceID.map({ $0 == campaign.brand_workspace_id })' in load
assert '.rpc("get_campaign_version_financial_terms"' in load
assert 'p_campaign_id: campaignID, p_campaign_version: versionNumber' in load
assert 'catch let error as PostgrestError where error.code == "PGRST202"' in load
legacy_call = load[load.index('error.code == "PGRST202"'):load.index('guard financialTerms != nil')]
assert legacy_call.index('try await requireEditorMembership(') < legacy_call.index('loadLegacyFinancialTerms(')
assert legacy_call.index('try await verifyOwner(') < legacy_call.index('loadLegacyFinancialTerms(')
assert 'else {\n            financialTerms = nil' in load
initial = load[:load.index('private static func requireEditorMembership(')]
for private_column in ('flat_pay_minor', 'planned_ad_budget_minor', 'product_terms', 'commission_terms'):
    assert private_column not in initial, f'Ordinary campaign reads still select {private_column}.'
root = Path(sys.argv[1]).parent
room = (root / 'CampaignRoomService.swift').read_text()
brief = room[room.index('static func brandContext('):room.index('static func creatorContext(')]
assert 'CampaignRoomBriefRow' in brief and 'version.kind == campaign.kind' in brief
assert not any(terms in brief for terms in ('flat_pay_minor', 'commission_terms', 'planned_ad_budget_minor'))
editor = (root / 'BrandCampaignDraftEditorView.swift').read_text()
assert editor.count('let financialTerms = snapshot.financialTerms') == 2
assert 'case .ownerAccessRequired, .financialTermsUnavailable: true' in source
assert 'error.code == "42501"' in source and 'snapshotError.deniesEditing' in editor
assert 'snapshotError.deniesEditing {\n                resetForAuthChange(nextOwnerID: nil)' in editor
print("Campaign snapshot and exact-version financial access wiring checks passed.")
PY
