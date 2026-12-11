#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
service="$repo_root/ios/Cosign/Sources/SupportTicketsService.swift"
backend="$repo_root/ios/Cosign/Sources/CosignBackend.swift"
assurance="$repo_root/ios/Cosign/Sources/StaffSupportAssuranceView.swift"
session_policy="$repo_root/ios/Cosign/Sources/StaffSensitiveSession.swift"
staff_queue="$repo_root/ios/Cosign/Sources/StaffSupportQueueView.swift"
test_source="$repo_root/ios/tests/staff-support-screenshot/StaffSupportScreenshotServiceTests.swift"
test_dir=$(mktemp -d "/tmp/cosign-staff-support-screenshot.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$service" "$backend" "$assurance" "$session_policy" "$staff_queue" "$test_source" "$test_dir" <<'PY'
from pathlib import Path
import sys

service_path, backend_path, assurance_path, session_policy_path, staff_queue_path, test_path, test_dir = map(Path, sys.argv[1:])
service = service_path.read_text()
backend = backend_path.read_text()
assurance = assurance_path.read_text()
session_policy = session_policy_path.read_text()
staff_queue = staff_queue_path.read_text()

def swift_decl(source: str, marker: str) -> str:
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

staff_screenshot = swift_decl(service, "static func staffScreenshot(")
attachment_rows = swift_decl(service, "private static func attachmentRows(")
staff_session_guard = swift_decl(service, "private static func verifyStaffScreenshotSession(")
owner_guard = swift_decl(service, "private static func verifyOwner(")
valid_timestamp = swift_decl(service, "private static func validTimestamp(")
page_date = swift_decl(service, "private static func pageDate(")
attachment_row = swift_decl(service, "private struct SupportTicketAttachmentRow: Decodable")
attachment_params = swift_decl(service, "private struct SupportTicketAttachmentListParameters: Encodable")
identity_policy = swift_decl(backend, "enum EmailRecoverySessionPolicy")
recovery_identity = swift_decl(backend, "static func recoveryIdentity(_ session: Session)")
verification_policy = swift_decl(assurance, "enum StaffSupportVerificationPolicy")
snapshot = swift_decl(session_policy, "struct StaffSensitiveSessionSnapshot")

# Exercise the real screenshot view's background clearing, identity fence,
# and case-scope close path without mounting SwiftUI or contacting a backend.
start = staff_queue.index("private struct StaffSupportScreenshotView: View")
screenshot_view = swift_decl(staff_queue, "private struct StaffSupportScreenshotView: View")
assert all(value in screenshot_view for value in (
    "available = false", "request = nil", "screenshot = nil", "status = nil"
)), "Backgrounding must clear screenshot, pending load, availability, and status."
is_current = swift_decl(screenshot_view, "private func isCurrent(_ attempt: UUID)")
assert "!Task.isCancelled" in is_current and "scenePhase == .active" in is_current
assert "EmailAuthService.activeRecoveryIdentity == identity" in is_current
load_screenshot = swift_decl(screenshot_view, "private func loadScreenshot(_ attempt: UUID)")
assert "guard isCurrent(attempt) else { return }" in load_screenshot
assert "failure == .unavailable || failure == .signedInAccountChanged" in load_screenshot
assert "onAccessLost()" in load_screenshot
case_detail = swift_decl(staff_queue, "private struct StaffSupportCaseDetailView: View")
case_content = swift_decl(case_detail, "private var caseContent: some View")
assert "StaffSupportScreenshotView(" in case_content and ".id(identity)" in case_content
close_case = swift_decl(staff_queue, "@MainActor\n    private func closeCaseAfterAccessLoss()")
assert "messages = []" in close_case and "dismiss()" in close_case
case_scope = swift_decl(staff_queue, "private func recheckCaseScope()")
assert "closeCaseAfterAccessLoss()" in case_scope

header = '''import Foundation

private enum MockFailure: Error { case signedOut }

struct ScreenshotTestUser { let id: UUID }
struct Session {
    let user: ScreenshotTestUser
    let accessToken: String
    let refreshToken: String
    let expiresAt: TimeInterval
    var isExpired: Bool { expiresAt <= Date().timeIntervalSince1970 }
}

enum SupportTicketServiceError: Error, Equatable {
    case invalidResult
    case signedInAccountChanged
    case unavailable
    case retryable
}

enum SupportTicketConversationHistoryPolicy {
    static func timestamp(_ value: String) -> Date? {
        ISO8601DateFormatter().date(from: value)
    }
}

final class ScreenshotScenario {
    var currentSession: Session?
    var metadataRows: [[String: Any]] = []
    var downloadBytes = Data()
    var afterMetadata: (() -> Void)?
    var afterDownloadResponse: (() -> Void)?
    var rpcCalls: [String] = []
    var requestedTicketIDs: [UUID] = []
    var downloadCount = 0
    var signedURLCount = 0
    var bucketIDs: [String] = []
    var objectPaths: [String] = []
    var storageAccessTokens: [String?] = []

    init(session: Session?) { currentSession = session }
}

final class MockAuth {
    let scenario: ScreenshotScenario
    init(_ scenario: ScreenshotScenario) { self.scenario = scenario }
    var currentSession: Session? { scenario.currentSession }
    var session: Session {
        get async throws {
            guard let session = scenario.currentSession else { throw MockFailure.signedOut }
            return session
        }
    }
}

struct MockResponse<Value> { let value: Value }

struct MockRPCBuilder {
    let scenario: ScreenshotScenario
    func execute<Value: Decodable>() async throws -> MockResponse<Value> {
        let data = try JSONSerialization.data(withJSONObject: scenario.metadataRows)
        let value = try JSONDecoder().decode(Value.self, from: data)
        scenario.afterMetadata?()
        return MockResponse(value: value)
    }
}

struct MockStorage {
    let scenario: ScreenshotScenario
    let accessToken: String?
    func from(_ bucketID: String) -> MockStorageBucket {
        MockStorageBucket(scenario: scenario, bucketID: bucketID, accessToken: accessToken)
    }
}

struct MockStorageBucket {
    let scenario: ScreenshotScenario
    let bucketID: String
    let accessToken: String?
    func download(path: String) async throws -> Data {
        scenario.downloadCount += 1
        scenario.bucketIDs.append(bucketID)
        scenario.objectPaths.append(path)
        scenario.storageAccessTokens.append(accessToken)
        let responseBytes = scenario.downloadBytes
        scenario.afterDownloadResponse?()
        return responseBytes
    }
    func createSignedURL(path: String, expiresIn: Int) async throws -> URL {
        scenario.signedURLCount += 1
        return URL(string: "https://example.invalid/signed")!
    }
}

final class SupabaseClient {
    let scenario: ScreenshotScenario
    let auth: MockAuth
    let storage: MockStorage
    let accessToken: String?

    init(scenario: ScreenshotScenario, accessToken: String? = nil) {
        self.scenario = scenario
        self.auth = MockAuth(scenario)
        self.storage = MockStorage(scenario: scenario, accessToken: accessToken)
        self.accessToken = accessToken
    }

    func rpc<Parameters: Encodable>(_ name: String, params: Parameters) -> MockRPCBuilder {
        scenario.rpcCalls.append(name)
        if let data = try? JSONEncoder().encode(params),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: String],
           let rawTicketID = object["p_ticket_id"],
           let ticketID = UUID(uuidString: rawTicketID) {
            scenario.requestedTicketIDs.append(ticketID)
        }
        return MockRPCBuilder(scenario: scenario)
    }
}

enum CosignBackend {
    static var configuredClient: SupabaseClient?
    static var client: SupabaseClient {
        get throws {
            guard let configuredClient else { throw MockFailure.signedOut }
            return configuredClient
        }
    }
    static func client(accessToken: String, session: URLSession) throws -> SupabaseClient {
        guard let configuredClient else { throw MockFailure.signedOut }
        return SupabaseClient(scenario: configuredClient.scenario, accessToken: accessToken)
    }
}

enum EmailAuthService {
'''
class_prefix = '''}

enum SupportTicketsService {
    private static let attachmentBucketID = "private-support-attachments"
    private static let maxAttachmentBytes = 2 * 1024 * 1024
    private struct OwnerRequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

'''
class_suffix = '''
    private static func mapCaseFailure(_ error: Error) -> SupportTicketServiceError { .retryable }
}
'''

generated = "\n".join([
    header,
    recovery_identity,
    class_prefix,
    attachment_row,
    attachment_params,
    staff_screenshot,
    attachment_rows,
    staff_session_guard,
    owner_guard,
    valid_timestamp,
    page_date,
    class_suffix,
    identity_policy,
    snapshot,
    verification_policy,
    test_path.read_text(),
])
(test_dir / "StaffSupportScreenshotServiceTests.swift").write_text(generated)
print("Staff screenshot UI background and access-loss source checks passed.")
PY

swiftc -parse-as-library "$test_dir/StaffSupportScreenshotServiceTests.swift" -o "$test_dir/staff-support-screenshot-tests"
"$test_dir/staff-support-screenshot-tests"
