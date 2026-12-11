#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
identity_view="$repo_root/ios/Cosign/Sources/OnboardingIdentityStepView.swift"
onboarding_start="$repo_root/ios/Cosign/Sources/OnboardingStartView.swift"

python3 - "$identity_view" "$onboarding_start" <<'PY'
from pathlib import Path
import sys

identity, start = (Path(path).read_text() for path in sys.argv[1:])

def block(source: str, marker: str) -> str:
    start_at = source.index(marker)
    opening = source.index("{", start_at)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start_at:index + 1]
    raise AssertionError(f"Unclosed Swift block: {marker}")

submit = block(identity, "private func submit() async {")
mismatch = block(submit, "} catch is SignupIdentityMismatchError {")
assert "await onResumeExistingSetup()" in mismatch, \
    "An idempotent signup result with different saved details must resume authoritative setup."
assert "Reload to continue." not in mismatch, \
    "Do not tell the user to reload without providing a reload action."

creator_route = block(start, "if role == .creator {")
brand_route = block(start, "} else {\n                        BrandIdentityStepView(")
assert "onResumeExistingSetup: { await chooseRole(.creator) }" in creator_route, \
    "Creator identity recovery must reload the signed-in account's saved Creator setup."
assert "onResumeExistingSetup: { await resumeBrand(workspaceID: nil) }" in brand_route, \
    "Brand identity recovery must resolve saved workspace membership and drafts."

assert "let loadCreatorConnections: (UUID) async throws -> [CreatorSocialConnection]" in start, \
    "Creator account reads must be bound to the owner of the resumed onboarding draft."
connections_loader = block(start, "loadCreatorConnections: { expectedOwnerID in")
assert "session.user.id == expectedOwnerID" in connections_loader and \
       "creatorUserID: expectedOwnerID" in connections_loader and \
       "client.auth.currentSession?.user.id == expectedOwnerID" in connections_loader and \
       "connections.allSatisfy({ $0.creator_user_id == expectedOwnerID })" in connections_loader, \
    "Reject social-account reads when the active identity changes before or during the owner-scoped request."
creator_resume = start.split(
    "case .draft(let ownerUserID, let profileID, let name, let handle, let screen, let existing):", 1
)[1].split("case .ready", 1)[0]
assert "actions.loadCreatorConnections(ownerUserID)" in creator_resume, \
    "Pass the exact resumed draft owner into the social-account query."
print("Onboarding identity mismatch recovery checks passed.")
PY

xcrun swiftc -frontend -parse \
    "$identity_view" \
    "$onboarding_start" \
    "$repo_root/ios/Cosign/Sources/OnboardingResumeService.swift"
