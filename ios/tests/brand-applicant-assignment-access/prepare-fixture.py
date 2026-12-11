"""Combine native Brand Applicants permission checks with synthetic Auth and database responses."""

from pathlib import Path
import sys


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
    raise AssertionError(f"Unclosed Swift declaration: {marker}")


fixtures = Path(__file__).resolve().parent
sources = fixtures.parents[2] / "ios/Cosign/Sources"
view = (sources / "BrandApplicantsView.swift").read_text()
service = (sources / "BrandApplicantsService.swift").read_text()
backend = (sources / "CosignBackend.swift").read_text()
fixture = (fixtures / "BrandApplicantAssignmentAccessTests.swift").read_text()

poll = declaration(view, "private func watchReviewAccess(")
assert ".task(id: reviewAccessTaskKey) { await watchReviewAccess() }" in view
assert ".task(id: realtimeTaskKey) { await listenForRealtimeInvalidations() }" in view
assert "scenePhase == .active" in poll and "try await Task.sleep(for: .seconds(15))" in poll
assert "await checkReviewAccess()" in poll and "realtime" not in poll.lower()
assert "case let .applicant(applicant) where canShowReviewContent:" in view
assert "case let .acceptedDeal(dealID, workspaceID) where canShowReviewContent:" in view
assert "refreshFailed: refreshFailed || !canReviewApplicants" in view
for operation in ("sendPass", "sendMarkUnderReview", "sendAccept"):
    assert "canReviewApplicants" in declaration(view, f"private func {operation}(")

fixture = fixture.replace("// Insert production canReview.",
                          declaration(service, "static func canReview("))
fixture = fixture.replace("// Insert production recoveryIdentity.",
                          declaration(backend, "static func recoveryIdentity(_ session: Session)"))
fixture = fixture.replace("// Insert production queue methods.", "\n\n    ".join(
    declaration(view, marker) for marker in (
        "private enum QueueFailure:",
        "private var canReviewApplicants:",
        "private var canShowReviewContent:",
        "private var hasCurrentReviewSession:",
        "private func watchReviewAccess(",
        "private func checkReviewAccess(",
        "private func watchAuthChanges(",
        "private func resetForContextChange(",
        "private func clearQueueAfterAccessFailure(",
        "private func clearLocalDecisionRecovery(",
        "private func decisionResponseIsCurrent(",
        "private func queueFailure(for error:",
    )
))

definitions = [
    declaration(backend, "enum EmailRecoverySessionPolicy {"),
    declaration(view, "enum BrandApplicantContextPolicy {"),
    declaration(view, "private enum BrandApplicantReviewAccess {"),
    *(declaration(service, marker) for marker in (
        "enum BrandApplicantsError: Error {",
        "private struct BrandApplicantReviewScope: Encodable {",
        "private struct BrandApplicantCampaignContext: Decodable {",
        "private struct BrandApplicantParameters: Encodable {",
    )),
]

Path(sys.argv[1]).write_text("\n\n".join([fixture, *definitions]) + "\n")
