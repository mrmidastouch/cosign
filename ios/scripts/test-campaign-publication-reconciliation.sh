#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
service="$repo_root/ios/Cosign/Sources/CampaignPublicationService.swift"
test_source="$repo_root/ios/Cosign/Tests/CampaignPublicationReconciliationTests.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-publication-reconciliation.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

{
    printf '%s\n' 'import Foundation'
    sed -n '/^enum CampaignPublicationReconciliation {/,/^}/p' "$editor"
    sed -n '/^enum CampaignPublicationOwnerPolicy {/,/^}/p' "$service"
} > "$test_dir/CampaignPublicationReconciliation.swift"

python3 - "$editor" "$service" "$test_source" "$test_dir/CampaignPublicationReconciliationTests.swift" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
service = Path(sys.argv[2]).read_text()
publication = source[source.index("@MainActor private func sendPublication()"):
                     source.index("@MainActor private func refreshIntake()")]
assert 'case "P0001", "55000":' in publication, "Definitive publish-state conflicts need reconciliation."
assert publication.index("CampaignPublicationService.publish(") < publication.index("confirmedListing: .publication(result)")
assert publication.index("guard refreshed, let publishedVersion else") < publication.index("CampaignEditorAttemptStore.clear("), \
    "Read current listing state before discarding the exact publication request."
assert "publishedVersion = result" not in publication and "Applications are open." not in publication
assert 'needsResumeValidation = true' in publication, "A failed conflict readback must block a stale publish."
assert 'snapshot.campaign.published_version' in source and 'intake = snapshot.campaign.application_intake' in source
assert '&& storedAttempts.contains { $0.operation == .publication || $0.operation == .intake }' in source
assert 'if terminalRetry {\n                loadError =' in source, \
    "Reopening an ended listing may recover its saved request without opening the editor."
assert 'This listing has ended. Retry the saved request to check its result.' in source
assert 'Text(endedListing ? "Listing ended" : "Campaign unavailable")' in source
assert 'if endedListing {\n                        if pendingPublication != nil || pendingIntake != nil' in source
assert "expectedActorID: attempt.actorID" in source, \
    "The saved Brand actor must own the publication request."
assert "CosignBackend.client(accessToken: session.accessToken)" in service, \
    "The publication RPC must be pinned to the initiating session token."
assert "try verifyOwner(" in service and "authClient: authClient" in service, \
    "Publication must reject a completion after the active account changes."
assert "authClient.auth.currentSession?.user.id" in service, \
    "The post-request owner check must use the already-loaded active session identity."
assert '.rpc(inviteOnly ? "publish_invite_only_campaign" : "publish_public_campaign"' in service \
    and "requestClient" in service, \
    "The publication RPC must use the pinned request client."
assert "This version is already live." in source and "A newer version is already live." in source, \
    "The Brand should be told when the version is already visible to Creators."
print("Campaign publication reconciliation wiring checks passed.")


def declaration(text, signature):
    start = text.index(signature)
    opening = text.index("{", start)
    depth = 1
    for index in range(opening + 1, len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return text[start:index + 1]
    raise AssertionError(f"Unclosed Swift declaration: {signature}")


# Compile the editor's real control flow with the test's in-memory dependencies.
methods = [
    "private var canPublish: Bool",
    "@MainActor private func beginSave() async",
    "@MainActor private func beginPublication() async",
    "@MainActor private func sendPublication() async",
    "@MainActor private func isCurrentEditorContext(\n        campaignID requestedCampaignID: UUID",
    "@MainActor private func isCurrentEditorContext(_ attempt: CampaignPublicationAttempt)",
    "@MainActor private func requireCurrentActor(_ expectedID: UUID)",
]
editor_types = [
    "private enum CampaignListingReceipt",
    "private enum CampaignEditorError:",
    "private struct CampaignEditorSaveAttempt",
    "private struct CampaignPublicationAttempt",
    "private enum CampaignEditorAttemptOperation:",
    "private struct StoredCampaignEditorAttempt:",
    "private enum CampaignEditorAttemptStoreError:",
]
fixture = Path(sys.argv[3]).read_text()
marker = "    // Insert production campaign publication methods."
assert fixture.count(marker) == 1
fixture = fixture.replace(marker, "    " + "\n\n    ".join(declaration(source, method) for method in methods))
types = [declaration(source, signature) for signature in editor_types]
types.append(declaration(service, "enum CampaignPublicationError:"))
intake_source = Path(sys.argv[1]).with_name("CampaignIntakeService.swift").read_text()
types.append("private " + declaration(intake_source, "enum CampaignIntakeReceiptPresentation {"))
Path(sys.argv[4]).write_text(fixture + "\n\n" + "\n\n".join(types) + "\n")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$editor" "$service"
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$test_dir/CampaignPublicationReconciliation.swift" \
    "$test_dir/CampaignPublicationReconciliationTests.swift" \
    -o "$test_dir/campaign-publication-reconciliation-tests"
"$test_dir/campaign-publication-reconciliation-tests"
