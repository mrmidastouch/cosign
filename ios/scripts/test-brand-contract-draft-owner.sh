#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"
view="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-contract-draft-owner.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
policy="$test_dir/BrandContractDraftOwnerPolicy.swift"

python3 - "$service" "$view" "$policy" <<'PY'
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
    declaration(service, "enum BrandContractDraftOwnerPolicy {") + "\n"
)

attempt = declaration(service, "struct BrandContractDraftAttempt: Codable, Equatable, Sendable {")
assert "let actorUserID: UUID" in attempt, \
    "A saved draft attempt must retain the Brand identity that created it."
save = declaration(service, "    static func saveDraft(")
assert "expectedActorID: attempt.actorUserID" in save and \
       "let (authClient, requestClient, sessionOwnerID)" in save and \
       "try await verifyOwner(" in save and \
       '.rpc("save_brand_contract_draft_payment_plan"' in save and "requestClient" in save, \
    "Draft writes must use the pinned initiating session, payment-plan RPC, and fence completion."
receipt = declaration(service, "    static func savedDraftVersion(")
assert '"get_my_brand_contract_draft_payment_plan_receipt"' in receipt and \
       "BrandContractDraftPaymentPlanParameters(attempt)" in save and \
       "BrandContractDraftPaymentPlanParameters(attempt)" in receipt and \
       "expectedActorID: attempt.actorUserID" in receipt and "try await verifyOwner(" in receipt, \
    "The read-only receipt must use the exact original actor and payment-plan payload."
pin = declaration(service, "    private static func ownerPinnedClients(")
assert "authClient.auth.session" in pin and \
       "CosignBackend.client(accessToken: session.accessToken)" in pin and \
       pin.count("BrandContractDraftOwnerPolicy.maySave(") == 2, \
    "Draft dispatch must verify the owner before and immediately before dispatch."
verify = declaration(service, "    private static func verifyOwner(")
assert "BrandContractDraftOwnerPolicy.maySave(" in verify and \
       "sessionOwnerID" in verify, \
    "A switched account must not receive the completion of the prior Brand save."

editor = declaration(view, "private struct BrandContractDraftEditor: View {")
assert "let expectedActorID: UUID?" in editor and \
       "expectedActorID: contractListOwnerID" in view and \
       "expectedActorID: contractAuthOwnerID" in view, \
    "Both contract entry points must bind the draft editor to their verified owner."
draft_save = declaration(editor, "    private func save() async {")
assert "guard let expectedActorID" in draft_save and \
       "actorUserID: expectedActorID" in draft_save, \
    "The draft editor must preserve its loaded Brand owner in the retry attempt."
assert draft_save.index("try BrandContractDraftAttemptStore.save(attempt)") < \
       draft_save.index("try await BrandContractsService.saveDraft(attempt)"), \
    "Persist the exact request before the first network write."
fresh_attempt = declaration(draft_save, "if pendingAttempt == nil {")
assert "expectedVersion: baseVersion" in fresh_attempt and "requestID: UUID()" in fresh_attempt
assert draft_save.count("BrandContractDraftAttempt(") == fresh_attempt.count("BrandContractDraftAttempt(") == 1
retry_guard = "guard let attempt = pendingAttempt, attempt.actorUserID == expectedActorID else { return }"
assert draft_save.index(retry_guard) < draft_save.index("try await BrandContractsService.saveDraft(attempt)"), \
    "Retry must send the stored attempt with its original version/request and verify its owner."
restoration = declaration(editor, "    private func restoreDraftSave(")
assert "BrandContractDraftAttemptStore.load(actorID: actorID, dealID: card.deal_id)" in restoration and \
       "applyDraftInputs(schedule: saved.paymentSchedule" in restoration and \
       "BrandContractsService.savedDraftVersion(for: saved)" in restoration and \
       "version <= currentVersion" in restoration and \
       "BrandContractDraftAttemptStore.clear(saved)" in restoration and \
       "BrandContractsService.saveDraft(" not in restoration, \
    "Reopening restores the original form and may confirm a save without writing."

print("Brand contract draft owner wiring checks passed.")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$policy" \
  "$repo_root/ios/Cosign/Tests/BrandContractDraftOwnerPolicyTests.swift" \
  -o "$test_dir/brand-contract-draft-owner-tests"
"$test_dir/brand-contract-draft-owner-tests"

"$swift_compiler" -frontend -parse "$service" "$view"
