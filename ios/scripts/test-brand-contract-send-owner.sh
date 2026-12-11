#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/DealContractLifecycleService.swift"
view="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-contract-send-owner.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
policy="$test_dir/DealContractLifecycleActorPolicy.swift"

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
    declaration(service, "enum DealContractLifecycleActorPolicy {") + "\n"
)

send = declaration(service, "    static func send(")
assert "actorUserID: UUID" in send and "actorUserID: actorUserID" in send
assert "expectedSession: EmailRecoverySessionPolicy.Identity\n" in send
assert "expectation: .sent, expectedSession: expectedSession" in send
for reviewed_field in ("p_expected_contract_version: expectedVersion", "p_expected_policy_version: policyVersion",
                       "p_expected_terms_sha256: termsSHA256", "p_request_id: requestID"):
    assert reviewed_field in send

run = declaration(service, "    private static func run<Parameters: Encodable>(")
owner_check = declaration(service, "    private static func verifyActiveOwner(")
assert run.count("verifyActiveOwner(context, expectedActorUserID: actorUserID)") == 2 and \
       "let activeOwnerID = context.authClient.auth.currentSession?.user.id" in owner_check and \
       "expectedActorID: expectedActorUserID, currentActorID: activeOwnerID" in owner_check and \
       "activeOwnerID == context.ownerID" in owner_check, \
    "Every lifecycle mutation must check the current account immediately before its RPC."
check_session = "try verifyActiveSession(context, expectedSession: expectedSession)"
assert run.index(check_session) < run.index("context.requestClient.rpc(") < run.rindex(check_session)
session_check = declaration(service, "    private static func verifyActiveSession(")
assert "context.sessionID == sessionID" in session_check
assert "context.authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expectedSession" in session_check

refresh = declaration(view, "    private func refreshLifecycleStatus() async {")
assert "requestSession = EmailAuthService.activeRecoveryIdentity" in refresh
assert refresh.index("expectedSession: session") < refresh.index("lifecycleActorSession = session")
assert refresh.index("lifecycleActorSession = session") < refresh.index("signatureDraft.refresh(for: currentBrandSignatureReview)")

review = declaration(view, "    private var currentBrandSignatureReview:")
for prerequisite in ("isCurrentSigningSession(session)", "!campaignSnapshotMismatch",
                     "!hasUnsavedDraftTerms", "status.contract_version == baseVersion"):
    assert prerequisite in review
assert "DealContractSignatureReview(brandDraft: status)" in review

current_session = declaration(view, "    private func isCurrentSigningSession(")
assert "session.sessionID != nil" in current_session and "session.ownerID == expectedActorID" in current_session
assert "EmailAuthService.activeRecoveryIdentity == session" in current_session
watch_session = declaration(view, "    private func watchSigningSession()")
assert watch_session.index("guard observed != active") < watch_session.index("signatureDraft.refresh(for: nil)")
assert ".task { await watchSigningSession() }" in view

binding = declaration(view, "    private func signatureInput<Value>(")
set_input = binding.index("signatureDraft[keyPath: keyPath] = value")
assert binding.index("lifecycleActorSession == session") < set_input
assert binding.index("currentBrandSignatureReview == review") < set_input
assert "signatureInput(for: review, session: session, \\.signature)" in view
assert "signatureInput(for: review, session: session, \\.consentAccepted)" in view
can_send = declaration(view, "    private var canSendCurrentDraft:")
assert "signatureDraft.confirmedSignature(for: review)" in can_send
assert "brandSendAttempt?.signatureValue == signature" in can_send

button = declaration(view, "    private var sendContractButton:")
submit_action = button.index("await sendContract(review: review, session: session)")
assert button.index("let session = lifecycleActorSession") < submit_action
assert button.index("let review = currentBrandSignatureReview") < submit_action

send_view = declaration(view, "    private func sendContract(")
confirmed = send_view.index("signatureDraft.confirmedSignature(for: review)")
matching_retry = send_view.index("pending.signatureValue == signature")
persist = send_view.index("DealContractBrandSendAttemptStore.save(pending, userID: actorUserID)")
dispatch = send_view.index("DealContractLifecycleService.send(")
assert send_view.index("currentBrandSignatureReview == review") < confirmed
assert send_view.index("lifecycleActorSession == session") < confirmed
assert confirmed < matching_retry < persist < send_view.index("signatureDraft.clearInput()") < dispatch
assert "let pending = existingAttempt ?? DealContractBrandSendAttempt(" in send_view
for value in ("review.dealID", "review.contractVersion", "review.policyVersion", "review.termsSHA256", "review.signatureKind"):
    assert value in send_view[confirmed:matching_retry]
assert "isCurrentSigningSession(session)" in send_view[:persist]
assert ": pending.requestID" in send_view[dispatch:] and "expectedSession: session" in send_view[dispatch:]
assert send_view.index("isCurrentSigningSession(session)", dispatch) < send_view.index("DealContractBrandSendAttemptStore.clear(pending)")

restore = declaration(view, "    private func restoreBrandSendAttempt(")
assert restore.index("DealContractBrandSendAttemptStore.load(") < restore.index("signatureDraft.clearInput()") < restore.index("brandSendAttempt = saved")
assert "signatureValue" not in restore and "consentAccepted" not in restore, \
    "Restoring a saved request must never restore approval input."

print("Brand contract status, controls, and retries share the exact session and reviewed signature evidence.")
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
  "$repo_root/ios/Cosign/Tests/DealContractLifecycleActorPolicyTests.swift" \
  -o "$test_dir/deal-contract-lifecycle-actor-policy-tests"
"$test_dir/deal-contract-lifecycle-actor-policy-tests"

"$swift_compiler" -frontend -parse "$service" "$view"
