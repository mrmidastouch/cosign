#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/CampaignIntakeService.swift"
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-intake-owner.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
policy="$test_dir/CampaignIntakeMutationOwnerPolicy.swift"

python3 - "$service" "$editor" "$policy" <<'PY'
from pathlib import Path
import sys

service_path, editor_path, policy_path = map(Path, sys.argv[1:])
service = service_path.read_text()
editor = editor_path.read_text()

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
    declaration(service_path.with_name("CampaignSnapshotService.swift").read_text(), "enum CosignApplicationIntake:") + "\n" +
    declaration(service, "enum CampaignIntakeMutationOwnerPolicy {") + "\n" +
    declaration(service, "enum CampaignIntakeReceiptPresentation {") + "\n"
)

for method in ("pause", "resume"):
    body = declaration(service, f"    static func {method}(")
    assert "expectedActorID: UUID" in body and \
           "expectedActorID: expectedActorID" in body, \
        f"{method} must forward the identity that owns the saved attempt."

set_mutation = declaration(service, "    private static func set(")
assert "authClient.auth.session" in set_mutation and \
       "CosignBackend.client(accessToken: session.accessToken)" in set_mutation and \
       "CampaignIntakeMutationOwnerPolicy.mayDispatch(" in set_mutation and \
       '.rpc("set_campaign_application_intake"' in set_mutation and \
       "requestClient" in set_mutation, \
    "Pause/resume must dispatch with the captured Brand session after owner checks."
assert set_mutation.count("CampaignIntakeMutationOwnerPolicy.mayDispatch(") == 3, \
    "The mutation must check ownership at session capture, just before dispatch, and after response."
assert "CampaignIntakeError.ownerChanged" in set_mutation, \
    "An owner switch must keep the exact saved request available for retry."

flow = declaration(editor, "    @MainActor private func changeIntake(")
assert flow.count("expectedActorID: attempt.actorID") == 4 and \
       "catch CampaignIntakeError.ownerChanged" in flow, \
    "The intake route must pass the persisted attempt owner and surface an actionable retry message."
assert "confirmedListing: receipt" in flow and "intake = confirmed" not in flow
assert flow.index("guard refreshed, let publishedVersion else") < flow.index("CampaignEditorAttemptStore.clear("), \
    "Keep the exact request until the current listing can be read."
assert "needsResumeValidation = true" in flow and "resumeValidationError = saveError" in flow
assert flow.index('if error.code == "42501"') < flow.rindex('CampaignEditorAttemptStore.clear('), \
    "Revoked ownership must hide the editor without losing the durable attempt."
assert 'storedAttempts.contains { $0.operation == .publication || $0.operation == .intake }' in editor
assert 'if let attempt = pendingIntake, isCurrentEditorContext(attempt)' in editor
assert 'if CampaignPublicationReconciliation.isEnded(campaignState), pendingPublication == nil, pendingIntake == nil { return }' in editor

print("Campaign intake owner wiring checks passed.")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$service" "$editor"
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$policy" \
  "$repo_root/ios/Cosign/Tests/CampaignIntakeMutationOwnerPolicyTests.swift" \
  -o "$test_dir/campaign-intake-owner-tests"
"$test_dir/campaign-intake-owner-tests"
