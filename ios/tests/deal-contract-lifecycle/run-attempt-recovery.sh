#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-contract-attempt.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

service="$repo_root/ios/Cosign/Sources/DealContractLifecycleService.swift"
view="$repo_root/ios/Cosign/Sources/DealContractLifecycleView.swift"
brand_service="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"
brand_view="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
creator_workspace="$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceService.swift"
signed_copy="$repo_root/ios/Cosign/Sources/SignedDealContractCopyView.swift"
readback_migration="$repo_root/supabase/migrations/20261122000100_signed_contract_signature_hash_readback.sql"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$service" "$view" "$brand_service" "$brand_view" "$creator_workspace" "$signed_copy"

python3 - "$service" "$view" "$brand_service" "$brand_view" "$creator_workspace" "$signed_copy" "$readback_migration" <<'PY'
from pathlib import Path
import sys

service, view, brand_service, brand_view, creator_workspace, signed_copy, migration = map(Path, sys.argv[1:])
service_text = service.read_text()
view_text = view.read_text()
brand_text = brand_service.read_text()
workspace_text = creator_workspace.read_text()
pdf_text = signed_copy.read_text()
sql_text = migration.read_text()

def declaration(source, start):
    first = source.index(start)
    opening = source.index('{', first)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == '{':
            depth += 1
        elif source[index] == '}':
            depth -= 1
            if depth == 0:
                return source[first:index + 1]
    raise AssertionError(f'Unclosed declaration: {start}')

store = declaration(service_text, 'enum DealContractLifecycleAttemptStore {')
clear = declaration(store, 'static func clear(_ attempt: DealContractLifecycleAttempt) throws {')
discard = declaration(store, 'static func discardUnrecoverable(userID: UUID, dealID: UUID) throws {')
assert clear.index('load(userID: attempt.actorUserID, dealID: attempt.dealID)') < clear.index('SecItemDelete(')
assert 'mayDelete(saved: saved, matching: attempt)' in clear, \
    'A Creator lifecycle response must clear only the exact stored version/signature/request attempt.'
assert 'guard savedAttempt == nil else' in discard and 'case .unavailable:' in discard, \
    'The explicit recovery discard must preserve valid attempts and Keychain-unavailable records.'
assert view_text.count('clearSavedAttempt(attempt)') >= 2, \
    'Success and definitive-failure paths must clear the exact attempt they resolved.'
refresh = declaration(view_text, 'private func refresh() async')
assert refresh.index('DealContractLifecycleService.hasReceipt(for: attempt, expectedSession: active)') < refresh.index('clearSavedAttempt(attempt)')
assert 'if confirmed, savedAttempt == attempt' in refresh, \
    'Status refresh must clear a lost-response attempt only after proving the exact receipt.'
assert 'DealContractLifecycleAttemptStore.clear(userID:' not in view_text, \
    'Lifecycle UI must not delete an attempt based only on a stale deal key.'

brand_store = declaration(service_text, 'enum DealContractBrandSendAttemptStore {')
brand_clear = declaration(brand_store, 'static func clear(_ attempt: DealContractBrandSendAttempt) throws {')
assert 'guard saved == attempt' in brand_clear and brand_clear.index('guard saved == attempt') < brand_clear.index('SecItemDelete('), \
    'Brand send cleanup must stay bound to the stored signature and request ID.'
brand_view_text = brand_view.read_text()
restore_send = declaration(brand_view_text, 'private func restoreBrandSendAttempt(')
assert 'DealContractBrandSendAttemptStore.clear' not in restore_send, \
    'A changed status or version must preserve an unconfirmed Brand send.'
brand_refresh = declaration(brand_view_text, 'private func refreshLifecycleStatus() async')
assert brand_refresh.index('hasReceipt(for: attempt)') < brand_refresh.index('DealContractBrandSendAttemptStore.clear(attempt)')
receipt = declaration(service_text, 'private static func hasReceipt(')
assert receipt.count('verifyActiveOwner(') == 2 and '.rpc("get_my_deal_contract_lifecycle_receipt"' in receipt, \
    'Receipt readback must use the pinned request actor before and after the read.'

for text in (
    "v_actor = v_deal.creator_user_id or",
    "'view_budget', v_deal.campaign_id",
    'contract.version = v_deal.current_contract_version',
    'v_brand.signature_sha256 is distinct from v_brand_signature_hash',
    'v_creator.signature_sha256 is distinct from v_creator_signature_hash',
):
    assert text in sql_text, f'Missing signed-record party/version/evidence guard: {text}'
assert '"get_signed_deal_contract_copy"' in pdf_text and \
       '"get_signed_deal_contract_record"' in pdf_text and \
       'error.code == "PGRST202"' in pdf_text, \
    'The PDF must use the exact-version, party-scoped RPC and keep the legacy reader for older schemas.'
assert 'expectedSnapshot.map({ $0.matches(workspace) }) ?? true' in workspace_text and \
       'workspace.campaign_version > 0' in workspace_text, \
    'The Creator workroom must retain the accepted campaign version and fail closed on a mismatched pinned snapshot.'
print('Deal contract attempt clear wiring and signed-record source checks passed.')
PY

sed -n '/^enum DealContractLifecycleAttemptClearPolicy {/,/^}/p' "$service" > "$test_dir/ClearPolicy.swift"
"$swift_compiler" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macosx$(xcrun --sdk macosx --show-sdk-version)" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/ClearPolicy.swift" \
    "$repo_root/ios/tests/deal-contract-lifecycle/DealContractLifecycleAttemptRecoveryTests.swift" \
    -o "$test_dir/deal-contract-attempt-recovery-tests"
"$test_dir/deal-contract-attempt-recovery-tests"
sh "$repo_root/ios/tests/deal-contract-signature-review/run.sh"
sh "$repo_root/ios/tests/deal-contract-lifecycle-session/run.sh"
