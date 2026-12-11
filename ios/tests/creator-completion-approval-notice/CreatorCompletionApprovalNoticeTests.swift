import Foundation

@main
enum CreatorCompletionApprovalNoticeTests {
    private static let notificationID = UUID()
    private static let ownerID = UUID()
    private static let campaignID = UUID()
    private static let dealID = UUID()
    private static let approvalRequestID = UUID()
    private static let laterRequestID = UUID()
    private static let zeroID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    private static let approvalPath = "/deals/\(dealID.uuidString.lowercased())/messages"
    private static let approvedAt = "2026-11-29T12:00:00.123456Z"
    private static let completionOnly = InAppNotificationInteractionPolicy.ReleaseDestinations(
        marketplace: false, dealCommunication: false, support: false, completion: true
    )

    static func main() async throws {
        let notice = try parsesCreatorApproval()
        try rejectsQueuedRouteChanges(notice)
        try verifiesOnlyTheRequestedApproval(notice)
        try rejectsMalformedReceipts(notice)
        try await verifiesExactRequestAndCapturedSession(notice)
        print("Creator completion approval passed exact notice routing, receipt matching, and signed-contract acceptance fields.")
        try await CircleJoinDecisionNoticeSessionTests.run()
    }

    private static func parsesCreatorApproval() throws -> CreatorCompletionApprovalNoticeTarget {
        let row = try notification()
        guard case .creatorCompletionApproved(let notice) = row.target(for: .creator) else {
            preconditionFailure("A valid Creator completion notice must carry its exact approval target.")
        }
        precondition(notice.notificationID == notificationID && notice.dealID == dealID && notice.completionRequestID == approvalRequestID)
        precondition(row.target(for: .brand) == nil, "The Creator approval has no Brand route.")
        let messagingOnly = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: true, support: false
        )
        precondition(InAppNotificationInteractionPolicy.openTarget(row, for: .creator, release: messagingOnly) == nil)
        precondition(InAppNotificationInteractionPolicy.openTarget(row, for: .creator, release: completionOnly) == .creatorCompletionApproved(notice))

        let malformed = try [
            ("missing deal", notification(structuredDealID: nil)),
            ("conflicting deal", notification(structuredDealID: UUID())),
            ("missing campaign", notification(structuredCampaignID: nil)),
            ("unexpected fragment", notification(path: approvalPath + "#approval")),
            ("unexpected query", notification(path: approvalPath + "?approval=1")),
            ("incorrect path", notification(path: approvalPath.replacingOccurrences(of: "/messages", with: "/summary"))),
            ("request aliases deal", notification(requestID: dealID)),
            ("zero request", notification(requestID: zeroID)),
            ("unknown event", notification(event: "future_completion_update")),
        ]
        for (reason, invalid) in malformed {
            precondition(invalid.target(for: .creator) == nil, "An invalid approval must not route: \(reason).")
        }
        return notice
    }

    private static func rejectsQueuedRouteChanges(_ target: CreatorCompletionApprovalNoticeTarget) throws {
        let current = try notification()
        let newerRequest = try notification(requestID: laterRequestID)
        let differentNotice = try notification(id: UUID())
        let queued = InAppNotificationInteractionPolicy.QueuedOpen(
            notificationID: notificationID, ownerID: ownerID, target: .creatorCompletionApproved(target)
        )
        precondition(queued.resolve(in: [current], ownerID: ownerID, role: .creator, release: completionOnly)?.id == notificationID)
        precondition(queued.resolve(in: [current], ownerID: UUID(), role: .creator, release: completionOnly) == nil)
        precondition(queued.resolve(in: [newerRequest], ownerID: ownerID, role: .creator, release: completionOnly) == nil)
        precondition(queued.resolve(in: [differentNotice], ownerID: ownerID, role: .creator, release: completionOnly) == nil)
    }

    private static func verifiesOnlyTheRequestedApproval(_ target: CreatorCompletionApprovalNoticeTarget) throws {
        let first = try record()
        let resolved = try CreatorCompletionApprovalNoticeRecord.resolve([first], target: target)
        precondition(resolved?.notification_id == notificationID && resolved?.deal_id == dealID)
        precondition(resolved?.completion_request_id == approvalRequestID && resolved?.contract_version == 3)
        precondition(resolved?.approved_at == approvedAt && resolved?.payment_blocker == nil)

        let blocked = try record(["payment_blocker": "unsupported_contract_payment_terms", "approved_at": "2026-11-29T12:00:00Z"])
        let approvedWithoutPaymentSetup = try CreatorCompletionApprovalNoticeRecord.resolve([blocked], target: target)
        precondition(approvedWithoutPaymentSetup?.payment_blocker == "unsupported_contract_payment_terms")
        let missing = try CreatorCompletionApprovalNoticeRecord.resolve([], target: target)
        precondition(missing == nil)

        let later = try record(["completion_request_id": laterRequestID.uuidString, "contract_version": 4,
                                "approved_at": "2026-11-30T12:00:00Z"])
        try expectMismatched([later], target: target)
        try expectMismatched([first, later], target: target)
        try expectMismatched([first, first], target: target)
    }

    private static func rejectsMalformedReceipts(_ target: CreatorCompletionApprovalNoticeTarget) throws {
        let malformed: [(String, [String: Any])] = [
            ("notification", ["notification_id": UUID().uuidString]),
            ("deal", ["deal_id": UUID().uuidString]),
            ("approval request", ["completion_request_id": UUID().uuidString]),
            ("empty version", ["contract_version": 0]),
            ("negative version", ["contract_version": -1]),
            ("invalid approval timestamp", ["approved_at": "approval-date-unavailable"]),
            ("missing timestamp text", ["approved_at": ""]),
            ("unsupported blocker", ["payment_blocker": "provider_failure_unrecognized"]),
            ("empty blocker", ["payment_blocker": ""]),
        ]
        for (label, fields) in malformed {
            try expectMismatched([record(fields)], target: target, context: label)
        }
    }

    private static func expectMismatched(
        _ rows: [CreatorCompletionApprovalNoticeRecord], target: CreatorCompletionApprovalNoticeTarget,
        context: String = "superseded or duplicate approval"
    ) throws {
        do {
            _ = try CreatorCompletionApprovalNoticeRecord.resolve(rows, target: target)
            preconditionFailure("A malformed approval must fail: \(context).")
        } catch InAppNotificationsError.mismatchedResult {
            return
        }
    }

    private static func verifiesExactRequestAndCapturedSession(_ target: CreatorCompletionApprovalNoticeTarget) async throws {
        let sessionID = UUID()
        let session = Session(ownerID: ownerID, sessionID: sessionID)
        let rotated = Session(ownerID: ownerID, sessionID: sessionID, revision: 2)
        let swapped = Session(ownerID: ownerID, sessionID: UUID())
        let identity = EmailAuthService.recoveryIdentity(session)
        let gateway = ApprovalGateway.shared
        let valid = try JSONSerialization.data(withJSONObject: [receiptPayload])
        gateway.reset(session: session, reply: .success(valid))
        gateway.beforeReply = { gateway.active = rotated }
        let confirmed = try await InAppNotificationsService.creatorCompletionApprovalNoticeRecord(target: target, expectedSession: identity)
        precondition(confirmed?.completion_request_id == approvalRequestID)
        precondition(gateway.requests.count == 1 && gateway.requests[0].accessToken == session.accessToken)
        precondition(gateway.requests[0].name == "get_my_creator_completion_approval_notice_record")
        precondition(gateway.requests[0].fields == [
            "p_notification_id": notificationID.uuidString, "p_deal_id": dealID.uuidString,
            "p_completion_request_id": approvalRequestID.uuidString,
        ])

        gateway.reset(session: session, reply: .success(valid))
        gateway.onPinnedClient = { gateway.active = swapped }
        await expectOwnerChanged { _ = try await InAppNotificationsService.creatorCompletionApprovalNoticeRecord(target: target, expectedSession: identity) }
        precondition(gateway.requests.isEmpty, "A replacement session must stop the original client before dispatch.")

        gateway.reset(session: session, reply: .success(valid))
        gateway.beforeReply = { gateway.active = swapped }
        await expectOwnerChanged { _ = try await InAppNotificationsService.creatorCompletionApprovalNoticeRecord(target: target, expectedSession: identity) }
        precondition(gateway.requests.count == 1, "A valid late response cannot publish after replacement.")

        gateway.reset(session: session, reply: .success(valid))
        gateway.beforeReply = { gateway.active = nil }
        await expectOwnerChanged { _ = try await InAppNotificationsService.creatorCompletionApprovalNoticeRecord(target: target, expectedSession: identity) }
        precondition(gateway.requests.count == 1)

        for code in ["PGRST202", "42501", "28000"] {
            gateway.reset(session: session, reply: .failure(PostgrestError(code: code)))
            do {
                _ = try await InAppNotificationsService.creatorCompletionApprovalNoticeRecord(target: target, expectedSession: identity)
                preconditionFailure("The client must expose the precise error used to select the destination state.")
            } catch let error as PostgrestError {
                precondition(error.code == code && gateway.requests.count == 1)
            }
        }
    }

    private static func expectOwnerChanged(_ operation: () async throws -> Void) async {
        do {
            try await operation()
            preconditionFailure("Approval data unexpectedly returned across sign-ins.")
        } catch InAppNotificationsError.ownerChanged {
            return
        } catch {
            preconditionFailure("The captured session guard must report ownerChanged.")
        }
    }

    private static func notification(
        id: UUID = notificationID, requestID: UUID = approvalRequestID, path: String = approvalPath,
        structuredDealID: UUID? = dealID, structuredCampaignID: UUID? = campaignID, event: String = "completion_approved"
    ) throws -> InAppNotificationRow {
        var row: [String: Any] = [
            "notification_id": id.uuidString, "event_type": event,
            "source_message_id": requestID.uuidString, "target_path": path, "created_at": approvedAt,
        ]
        row["deal_id"] = structuredDealID?.uuidString
        row["campaign_id"] = structuredCampaignID?.uuidString
        return try JSONDecoder().decode(InAppNotificationRow.self, from: JSONSerialization.data(withJSONObject: row))
    }

    private static var receiptPayload: [String: Any] {
        [
            "notification_id": notificationID.uuidString, "deal_id": dealID.uuidString,
            "completion_request_id": approvalRequestID.uuidString, "contract_version": 3,
            "approved_at": approvedAt,
        ]
    }

    private static func record(_ changes: [String: Any] = [:]) throws -> CreatorCompletionApprovalNoticeRecord {
        let data = try JSONSerialization.data(withJSONObject: receiptPayload.merging(changes) { _, new in new })
        return try JSONDecoder().decode(CreatorCompletionApprovalNoticeRecord.self, from: data)
    }
}

struct Session: Sendable {
    struct User: Sendable { let id: UUID }

    let user: User
    let accessToken: String

    init(ownerID: UUID, sessionID: UUID, revision: Int = 1) {
        user = User(id: ownerID)
        let encoded = try! JSONEncoder().encode(["session_id": sessionID.uuidString, "revision": String(revision)])
        let payload = encoded.base64EncodedString().replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        accessToken = "fixture.\(payload).fixture"
    }
}

struct PostgrestError: Error { let code: String }

struct ApprovalRequest {
    let name: String
    let accessToken: String?
    let fields: [String: String]
}

final class ApprovalGateway: @unchecked Sendable {
    // The fixture is serial. Hook closures run within the active read task.
    static let shared = ApprovalGateway()
    var active: Session?
    var onPinnedClient: (() -> Void)?
    var beforeReply: (() -> Void)?
    var requests: [ApprovalRequest] = []
    var reply: Result<Data, PostgrestError> = .success(Data("[]".utf8))

    func reset(session: Session, reply: Result<Data, PostgrestError>) {
        active = session
        onPinnedClient = nil
        beforeReply = nil
        requests = []
        self.reply = reply
    }
}

struct MockAuth {
    var currentSession: Session? { ApprovalGateway.shared.active }
    var session: Session {
        get async throws {
            guard let currentSession else { throw InAppNotificationsError.ownerChanged }
            return currentSession
        }
    }
}

struct MockApprovalRPC {
    let request: ApprovalRequest

    func execute<Value: Decodable>() async throws -> MockNoticeResponse<Value> {
        let gateway = ApprovalGateway.shared
        gateway.requests.append(request)
        await Task.yield()
        gateway.beforeReply?()
        let value = try JSONDecoder().decode(Value.self, from: gateway.reply.get())
        return MockNoticeResponse(value: value)
    }
}

struct MockNoticeResponse<Value: Decodable> {
    let value: Value
}

struct SupabaseClient {
    let accessToken: String?
    var auth: MockAuth { MockAuth() }

    func rpc<Params: Encodable>(_ name: String, params: Params) throws -> MockApprovalRPC {
        precondition([
            "get_my_creator_completion_approval_notice_record",
            "get_my_creator_circle_join_decision_notice",
        ].contains(name), "The notice fixture supports only exact, read-only endpoints.")
        let data = try JSONEncoder().encode(params)
        let fields = try JSONDecoder().decode([String: String].self, from: data)
        return MockApprovalRPC(request: ApprovalRequest(name: name, accessToken: accessToken, fields: fields))
    }
}

enum CosignBackend {
    static var client: SupabaseClient {
        get throws { SupabaseClient(accessToken: nil) }
    }

    static func client(accessToken: String) throws -> SupabaseClient {
        ApprovalGateway.shared.onPinnedClient?()
        return SupabaseClient(accessToken: accessToken)
    }
}
