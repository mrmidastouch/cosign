#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
python3 - "$repo_root" <<'PY'
from pathlib import Path
import subprocess
import sys
import tempfile

repo = Path(sys.argv[1])
sources = repo / "ios/Cosign/Sources"
tests = repo / "ios/tests/onboarding-completion-recovery"
draft_source = (sources / "OnboardingDraftService.swift").read_text()
start_source = (sources / "OnboardingStartView.swift").read_text()

def declaration(source: str, marker: str) -> str:
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for end in range(opening, len(source)):
        if source[end] == "{":
            depth += 1
        elif source[end] == "}":
            depth -= 1
            if depth == 0:
                return source[start:end + 1]
    raise AssertionError(f"Unclosed declaration: {marker}")


def compile_and_run(test: Path, helper: Path, directory: Path) -> None:
    binary_path = directory / test.stem
    subprocess.run(["xcrun", "swiftc", str(helper), str(test), "-o", str(binary_path)], check=True)
    subprocess.run([str(binary_path)], check=True)


assert "finishBrandSetup(workspaceID: workspaceID, draft: draft)" in start_source
assert "catch OnboardingDraftError.changedOrUnavailable {" in start_source
assert "await resumeBrand(workspaceID: workspaceID)" in start_source
creator = declaration(draft_source, "static func completeCreator(")
brand = declaration(draft_source, "static func completeBrand(")
completion = declaration(draft_source, "private static func complete(")
readiness = declaration(draft_source, "private static func readReadyProfile(")
request_context = declaration(draft_source, "private static func requestContext(")
verify_owner = declaration(draft_source, "private static func verifyActiveOwner(")
creator_finish = declaration(start_source, "private func finishCreatorSetup(")
brand_finish = declaration(start_source, "private func finishBrandSetup(")
resume_source = (repo / "ios/Cosign/Sources/OnboardingResumeService.swift").read_text()

for body, kind in ((creator, "creator"), (brand, "brand")):
    assert "requestContext(expectedOwnerID: expectedOwnerID)" in body
    assert f"complete(\n                .{kind}," in body
    assert "profileID: profileID" in body
    assert "expectedRevision: expectedRevision" in body
    assert "requestID: requestID" in body
    assert "context: context" in body

assert completion.count('.rpc("complete_\\(kind.rawValue)_onboarding"') == 1
assert "verifyActiveOwner(context)" in completion
assert "Task.checkCancellation()" in completion
assert "readReadyProfile(kind, profileID: profileID, ownerID: context.ownerID)" in completion
assert "verifyOwner: { try await verifyActiveOwner(context) }" in completion
assert "httpStatus: (error as? HTTPError)?.response.statusCode" in completion
assert (
    ".rpc(" not in completion[completion.index("} catch {"):]
), "Recovery must be a read-only readiness check, never a completion retry."

assert "IdentityService.loadAccountSignupIdentities()" in readiness
assert "identities.ownerUserID == ownerID" in readiness
assert "identities.creator?.profileID == profileID" in readiness
assert "OnboardingResumeService.creator(\n                    knownIdentities: identities" in readiness
assert "case .ready(let readyProfileID)" in readiness
assert 'identities.brands.first(where: { $0.profileID == profileID })' in readiness
assert "selectedWorkspaceID: workspace.workspaceID, knownIdentities: identities" in readiness
assert "workspaceID == workspace.workspaceID" in readiness
assert "session.user.id == expectedOwnerID" in request_context
assert "CosignBackend.client(accessToken: session.accessToken)" in request_context
assert "ownerID: session.user.id" in request_context
assert "activeSession.user.id == context.ownerID" in verify_owner

assert "actions.completeCreator(\n                draft.profile_id, draft.revision, completionRequestID(for: draft.profile_id),\n                draft.owner_user_id" in creator_finish
assert "guard completedProfileID == draft.profile_id" in creator_finish
assert "stage = .saved(.creator, .complete)" in creator_finish
assert "actions.completeBrand(\n                draft.profile_id, draft.revision, completionRequestID(for: draft.profile_id),\n                draft.owner_user_id" in brand_finish
assert "guard completedProfileID == draft.profile_id" in brand_finish
assert "stage = .brandDesk(workspaceID: workspaceID)" in brand_finish

resume_brand = declaration(start_source, "private func resumeBrand(workspaceID: UUID?")
assert "case .ready(let selectedID, _, _)" in resume_brand
assert "stage = .brandDesk(workspaceID: selectedID)" in resume_brand
assert "await actions.loadBrandResume(workspaceID)" in resume_brand

role_desk_source = (repo / "ios/Cosign/Sources/RoleDeskViews.swift").read_text()
selected_role_desk = declaration(role_desk_source, "struct SelectedRoleDeskEntryView:")
assert "selectedBrandWorkspaceID: UUID? = nil" in selected_role_desk
assert "if role == .brand, let selectedBrandWorkspaceID" in selected_role_desk
assert "await selectBrand(selectedBrandWorkspaceID)" in selected_role_desk
assert "OnboardingResumeService.brand(selectedWorkspaceID: workspaceID)" in selected_role_desk
assert "guard selectedID == workspaceID" in selected_role_desk
assert "retryBrandWorkspaceID = workspaceID" in selected_role_desk
assert "if let selectedID { await selectBrand(selectedID) }" in selected_role_desk
assert "case .failed:" in selected_role_desk

creator_resume = declaration(resume_source, "static func creator(")
brand_resume = declaration(resume_source, "static func brand(")
assert 'case "complete":' in creator_resume
assert "guard published else" in creator_resume
assert "return .ready(profileID: creator.profileID)" in creator_resume
assert "if profile.published_at != nil" in brand_resume
assert "return .ready(" in brand_resume

creator_call = """try await OnboardingDraftService.completeCreator(
                    profileID: profileID, expectedRevision: revision, requestID: requestID,
                    expectedOwnerID: ownerID
                )"""
brand_call = """try await OnboardingDraftService.completeBrand(
                    profileID: profileID, expectedRevision: revision, requestID: requestID,
                    expectedOwnerID: ownerID
                )"""
assert creator_call in start_source
assert brand_call in start_source
assert "completionRequestID(for: draft.profile_id)" in start_source
assert "draft.owner_user_id" in start_source

profile_source = (sources / "ProfileEditorView.swift").read_text()
fixture = (tests / "PublicProfileTextRejectionTests.swift").read_text()
for role in ("Creator", "Brand"):
    method = declaration(
        profile_source,
        f"@MainActor private func resolve(\n        _ error: PostgrestError, attempt: Pending{role}ProfileSave,",
    )
    fixture = fixture.replace(f"// Insert {role} resolve method.", method)
    request = f"struct Pending{role}ProfileSave:"
    fixture += "\n\n" + declaration(profile_source, f"private {request}")
    review = (sources / f"{role}ReviewStepView.swift").read_text()
    finish = declaration(review, "private func finishSetup()")
    assert "catch let rejection as PublicProfileTextRejection" in finish
    assert "finishError = rejection.localizedDescription" in finish
    assert "finishing = false" in finish[finish.index("catch let rejection as PublicProfileTextRejection"):]

identity_source = (sources / "OnboardingIdentityStepView.swift").read_text()
assert "PublicProfileTextRejection.identity.localizedDescription" in identity_source
assert "postgresCode: error.code, message: error.message" in identity_source
fixture = fixture.replace(
    "// Insert production onboarding methods.",
    "\n\n    ".join([
        declaration(draft_source, "private struct RequestContext"),
        declaration(draft_source, "private enum CompletionKind"),
        creator,
        brand,
        completion,
        request_context,
        verify_owner,
        declaration(draft_source, "static func loadUnpublishedIdentity("),
        declaration(draft_source, "static func saveUnpublishedIdentity("),
    ]),
)
for marker in (
    "enum PublicProfileTextRejection:",
    "enum OnboardingDraftError:",
    "private struct CompleteOnboardingParameters:",
    "struct OnboardingProfileIdentity:",
    "private struct OnboardingProfileIdentityUpdate:",
):
    fixture += "\n\n" + declaration(draft_source, marker)

correction = (tests / "OnboardingIdentityCorrectionTests.swift").read_text()
correction = correction.replace(
    "// Insert production correction stage methods.",
    "\n\n    ".join(declaration(start_source, marker) for marker in (
        "private func openIdentityCorrection(",
        "private func returnFromIdentityCorrection(",
        "private func isCurrentOnboardingOwner(",
    )),
)
fixture += "\n\n" + correction
assert "returnFromIdentityCorrection(" in start_source[start_source.index("case .correctIdentity(let role"):]
assert "expectedOwnerID: identity.owner_user_id" in declaration(start_source, "private func returnFromIdentityCorrection(")
assert "await actions.loadCreatorResume()" in declaration(start_source, "private func chooseRole(")
assert "stage = .creatorReview(" in declaration(start_source, "private func chooseRole(")
assert "stage = .brandReview(" in resume_brand
assert "onCreated: { _ in onReturnToReview() }" in identity_source
assert "identity, workspaceID: workspaceID, name: name, handle: handle" in identity_source

with tempfile.TemporaryDirectory(prefix="cosign-onboarding-completion-recovery-") as directory:
    temp = Path(directory)
    helper = sources / "OnboardingCompletionRecoveryPolicy.swift"
    compile_and_run(tests / "OnboardingCompletionRecoveryPolicyTests.swift", helper, temp)
    profile_test = temp / "PublicProfileTextRejectionTests.swift"
    profile_test.write_text(fixture + "\n")
    compile_and_run(profile_test, helper, temp)

print("Creator/Brand completion recovery uses exact owner-scoped ready-state reads without resubmitting.")
PY
