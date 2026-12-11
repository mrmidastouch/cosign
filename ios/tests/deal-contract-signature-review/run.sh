#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-contract-signature-review.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
source_dir="$repo_root/ios/Cosign/Sources"

xcrun swiftc -parse "$source_dir/DealContractLifecycleService.swift" "$source_dir/DealContractLifecycleView.swift"
python3 - "$source_dir" "$test_dir/ContractReview.swift" <<'PY'
import sys
from pathlib import Path

source_dir, destination = map(Path, sys.argv[1:])
service = (source_dir / "DealContractLifecycleService.swift").read_text()
deals = (source_dir / "CreatorDealsService.swift").read_text()
brand_contracts = (source_dir / "BrandContractsService.swift").read_text()
view = (source_dir / "DealContractLifecycleView.swift").read_text()


def declaration(source, marker):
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
    raise AssertionError(f"Unclosed declaration: {marker}")


review_controls = view[view.index("        case .creatorReview:"):view.index("        case .signed:")]
assert "DealContractSignatureReview(status: status)" in review_controls
assert "signatureInput(for: review, \\.signature)" in review_controls
assert "signatureInput(for: review, \\.consentAccepted)" in review_controls
assert "signatureDraft.confirmedSignature(for: review) == nil" in review_controls
assert "await sign(status, review: review)" in review_controls

input_binding = declaration(view, "private func signatureInput<Value>(")
assert input_binding.index("guard currentSignatureReview == review") < input_binding.index("signatureDraft[keyPath: keyPath] = value")
submit = declaration(view, "private func sign(")
assert submit.index("currentSignatureReview == review") < submit.index("confirmedSignature(for: review)") < submit.index("attemptFor(")
assert "signatureKind: review.signatureKind" in submit

current_review = declaration(view, "private var currentSignatureReview:")
for prerequisite in ("!statusNeedsRefresh", "!campaignSnapshotMismatch", "installmentTermsAreConfirmed"):
    assert prerequisite in current_review
assert "displayedStatus.flatMap(DealContractSignatureReview.init(status:))" in current_review

refresh = declaration(view, "private func refresh() async")
publish = refresh[refresh.index("let updated ="):refresh.index("DealContractLifecycleService.hasReceipt(")]
active_check = publish.rindex("EmailAuthService.activeRecoveryIdentity == active")
draft_refresh = publish.index("signatureDraft.refresh(for: currentSignatureReview)")
assert active_check < publish.index("status = updated") < draft_refresh
assert active_check < publish.index("installmentDeliverableTitles = updatedDeliverableTitles") < draft_refresh
assert active_check < publish.index("campaignSnapshotMismatch = DealContractCampaignSnapshotIntegrityPolicy") < draft_refresh
assert "signatureDraft = DealContractSignatureDraft()" in declaration(view, "private func resetLoadedAgreement()")
print("Creator countersign controls and submit share the current reviewed revision.")


models = [
    declaration(deals, "enum CosignDealStage:"),
    declaration(brand_contracts, "struct BrandContractInstallmentTerm:"),
]
models.extend(declaration(service, marker) for marker in (
    "enum DealContractLifecycleState:",
    "enum DealContractSignatureKind:",
    "struct DealContractDraftTerms:",
    "struct DealContractCategoryDetails:",
    "struct DealContractExample:",
    "struct DealContractShopImage:",
    "struct DealContractSelectedAccount:",
    "struct DealContractCommercialTerms:",
    "struct DealContractLifecycleStatus:",
    "struct DealContractSignatureReview:",
    "struct DealContractSignatureDraft {",
))
destination.write_text("import Foundation\n\n" + "\n\n".join(models) + "\n")
PY

xcrun swiftc -swift-version 6 "$test_dir/ContractReview.swift" \
    "$repo_root/ios/tests/deal-contract-signature-review/DealContractSignatureReviewTests.swift" \
    -o "$test_dir/contract-review-tests"
"$test_dir/contract-review-tests"
