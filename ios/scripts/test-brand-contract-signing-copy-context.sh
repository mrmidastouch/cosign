#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
source="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"

swiftc -frontend -parse "$source"
python3 - "$source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()

def block(text: str, marker: str) -> str:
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

header = block(source, "private var draftHeader: some View")
assert '"PRIVATE DRAFT · VERSION \\(baseVersion)"' in header, \
    "Keep the exact private draft version visible in the signing context."
assert 'Text(card.campaign_title ?? (card.campaign_kindLabel + " partnership"))' in header, \
    "Keep the campaign identity visible above the signature controls."
assert 'Text("Draft for \\(card.creator_display_name) · @\\(card.creator_handle)")' in header, \
    "Keep both Creator party identifiers visible above the signature controls."

draft_editor = block(source, "private struct BrandContractDraftEditor: View {")
sign_panel = block(draft_editor, "else if let review = currentBrandSignatureReview, let session = lifecycleActorSession,")
assert "brandSendAttempt == nil" in sign_panel, \
    "Select copy according to whether this is a first send or an uncertain delivery retry."
assert '"Signing records your signature with these exact terms and sends them to the Creator for review."' in sign_panel, \
    "Before signing, describe the action in future tense rather than claiming it is already recorded."
assert '"Signature delivery is unconfirmed. Enter the original signature and accept the consent again to retry."' in sign_panel, \
    "When delivery is uncertain, explain that the original signature and fresh consent are required."
assert "Your signature is recorded with these exact terms." not in source, \
    "Do not tell the Brand the signature is recorded before the signing action."
assert source.count("Enter the original signature and accept the consent again to retry.") == 1, \
    "Keep the uncertain-delivery instruction in one place instead of duplicating it."
assert sign_panel.count(".disabled(lifecycleLoading || sending)") == 2 and \
       "signatureInput(for: review, session: session" in sign_panel, \
    "Keep both inputs tied to the review and session, and disable editing while checking or sending."

send_button = block(draft_editor, "private var sendContractButton: some View")
assert '"Sign and send to Creator" : "Retry signature and send"' in send_button, \
    "Preserve the first-send and same-attempt retry labels."
assert "guard let session, let review else { return }" in send_button and \
       "Task { await sendContract(review: review, session: session) }" in send_button and \
       ".disabled(!canSendCurrentDraft)" in send_button, \
    "Pass the exact review and session to the send callback and retain its eligibility gate."

print("Brand contract signing-context copy checks passed.")
PY
