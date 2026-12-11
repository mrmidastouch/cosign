#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
view_source="$repo_root/ios/Cosign/Sources/CreatorReferralProgramView.swift"
service_source="$repo_root/ios/Cosign/Sources/ReferralProgramService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-referral-presentation.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source" "$service_source"

python3 - "$view_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
marker = "private func programCard(_ value: ReferralProgramDashboard)"
start = source.index(marker)
opening = source.index("{", start)
depth = 0
for index in range(opening, len(source)):
    if source[index] == "{":
        depth += 1
    elif source[index] == "}":
        depth -= 1
        if depth == 0:
            card = source[start:index + 1]
            break
else:
    raise AssertionError("Unclosed referral program card declaration")

assert "ViewThatFits(in: .horizontal)" in card, \
    "The referral status and audience label should adapt to narrow widths."
assert card.count("Text(\"Creator + Brand referrals\")") == 2, \
    "Both compact and stacked referral card headers should identify the audience."
assert card.count(".fixedSize(horizontal: true, vertical: false)") == 2, \
    "The compact header should keep both labels intact so the stacked fallback is selected when they do not fit."
assert ".fixedSize(horizontal: false, vertical: true)" in card, \
    "The stacked audience label should wrap at accessibility text sizes."
print("Creator referral card header adaptation passed")
PY

sed -n '/^enum ReferralClaimGate:/,/^}/p' "$service_source" > "$test_dir/main.swift"
cat >> "$test_dir/main.swift" <<'SWIFT'

precondition(ReferralClaimGate(code: "55000", message: "referral_program_not_available") == .programUnavailable)
precondition(ReferralClaimGate(code: "42501", message: "referral_access_disabled") == .accessDisabled)
precondition(ReferralClaimGate(code: "42501", message: "referral_program_not_available") == nil)
precondition(ReferralClaimGate(code: "55000", message: "referral_access_disabled") == nil)
precondition(ReferralClaimGate(code: "42501", message: "permission denied") == nil)
precondition(ReferralClaimGate(code: nil, message: "referral_program_not_available") == nil)
precondition(ReferralClaimGate.programUnavailable.message != ReferralClaimGate.accessDisabled.message)
print("Exact referral claim gate classification passed.")
SWIFT
"$swift_compiler" \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macosx$(xcrun --sdk macosx --show-sdk-version)" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/main.swift" -o "$test_dir/referral-gates"
"$test_dir/referral-gates"

python3 - "$view_source" "$service_source" <<'PY'
from pathlib import Path
import sys

view, service = (Path(path).read_text() for path in sys.argv[1:])
claim_service = service.split("static func claim(", 1)[1].split("static func recoverClaims(", 1)[0]
assert "ReferralClaimRequestStore.retain(ownerID: expectedOwnerID, currency: currencyCode)" in claim_service
assert "ReferralClaimRequestStore.clear" not in claim_service
gate_adapter = claim_service.split("catch let error as PostgrestError", 1)[1]
assert gate_adapter.index("try verifyOwner(") < gate_adapter.index("if let gate = ReferralClaimGate(")
claim_view = view.split("private func claim(currency:", 1)[1]
assert "claimGate == nil" in claim_view
assert claim_view.index("if activeOwnerID != ownerID") < claim_view.index("if let gate = error as? ReferralClaimGate")
gate_branch = claim_view.split("if let gate = error as? ReferralClaimGate", 1)[1]
assert gate_branch.index("generation += 1") < gate_branch.index("claimGate = gate")
assert "We couldn’t confirm that claim" in gate_branch
assert 'Button("Refresh referral status") { Task { await reload() } }' in view
reload = view.split("private func reload()", 1)[1].split("private func watchAuthChanges()", 1)[0]
assert "dashboard = loaded\n            claimGate = nil" in reload
assert "recoverClaims(expectedOwnerID: authenticatedOwner)" in reload
assert "claimGate = nil" not in reload.split("} catch {")[-1]
print("Referral claim refresh and receipt recovery wiring passed.")
PY
