"""Combine native campaign tracking with in-memory Auth, RPC and Edge fixtures."""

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
calendar = (sources / "CreatorCampaignCalendarView.swift").read_text()
backend = (sources / "CosignBackend.swift").read_text()
deals = (sources / "CreatorDealsService.swift").read_text()
performance = (sources / "CreatorPerformanceService.swift").read_text()
fixture = (fixtures / "CampaignPostLinkSessionTests.swift").read_text()

service = declaration(calendar, "private enum CreatorCampaignPostTrackingService {")
fixture = fixture.replace("// Insert production post link service methods.", "\n\n    ".join(
    declaration(service, marker) for marker in (
        "private static func checkSession(",
        "private static func withPinnedClient<Response>(",
        "static func list(",
        "static func link(",
        "static func receipt(",
        "static func refresh(",
        "private static func isValid(",
    )
))

performance_service = declaration(performance, "enum CreatorPerformanceService {")
fixture = fixture.replace("// Insert production TikTok refresh methods.", "\n\n    ".join(
    declaration(performance_service, marker) for marker in ("static func refresh(", "private static func parseDate(")
))

fixture = fixture.replace("// Insert production saved-link view methods.", "\n\n    ".join(
    declaration(calendar, marker) for marker in (
        "private var isPostOperationActive:",
        "private var isCurrentSession:",
        "private var canCheckSavedLink:",
        "private var canUseCandidates:",
        "private func canRetryLink(",
        "private func checkSavedLink(",
        "private func performLink(",
        "private func reload(preserveMessage:",
        "private func isCurrentCandidateRead(",
        "private func isCurrentLink(",
        "private func linkedReadback(",
        "private func clearSavedLink(",
        "private func confirmSavedLink(",
    )
))

fixture = fixture.replace("// Insert production session identity.",
                          declaration(backend, "static func recoveryIdentity(_ session: Session)"))
definitions = [
    declaration(backend, "enum EmailRecoverySessionPolicy {"),
    declaration(deals, "enum CreatorDealPageRules {"),
    *(declaration(calendar, marker) for marker in (
        "enum CreatorCampaignCalendarError: Error, Equatable {",
        "private struct CreatorCampaignPostCandidate: Decodable, Identifiable {",
        "enum CreatorCampaignPostPlatform {",
        "enum CreatorCampaignPostTimestampPolicy {",
        "enum CreatorCampaignPostAccessPolicy {",
        "enum CreatorCampaignPostLinkReconciliationPolicy {",
        "enum CreatorCampaignPostLinkAvailabilityPolicy {",
        "private struct CreatorCampaignPostLinkAttempt: Codable, Equatable {",
        "private struct CreatorCampaignPostCandidatesParameters: Encodable {",
        "private struct CreatorCampaignPostLinkReceiptParameters: Encodable {",
        "private struct CreatorCampaignPostLinkParameters: Encodable {",
        "private struct CreatorYouTubeCampaignPostLinkParameters: Encodable {",
        "private struct CreatorCampaignPostLinkReceipt: Decodable {",
        "private struct YouTubeCampaignPostRefreshParameters: Encodable {",
        "private struct YouTubeCampaignPostRefreshReceipt: Decodable {",
        "private struct YouTubeCampaignPostFunctionError: Decodable {",
        "private struct InstagramPostSyncFunctionError: Decodable {",
        "private struct CreatorInstagramPostRefreshParameters: Encodable {",
        "private struct InstagramPostRefreshReceipt: Decodable {",
        "enum InstagramCampaignPostSyncFailurePolicy {",
    )),
    *(declaration(performance, marker) for marker in (
        "private struct CreatorPerformanceRefreshParameters: Encodable {",
        "private struct CreatorPerformanceRefreshReceipt: Decodable {",
        "enum CreatorPerformanceRefreshContext: Equatable {",
        "enum CreatorPerformanceServiceError: Error, Equatable {",
        "enum CreatorPerformanceRefreshFailurePolicy {",
        "private struct CreatorPerformanceRefreshFunctionError: Decodable {",
    )),
]

Path(sys.argv[1]).write_text("\n\n".join([fixture, *definitions]) + "\n")
