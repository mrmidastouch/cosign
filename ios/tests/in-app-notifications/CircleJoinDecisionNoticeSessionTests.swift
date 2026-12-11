import Foundation

enum CircleJoinDecisionNoticeSessionTests {
    private static let circleID = UUID()
    private static let olderDecline = CircleJoinDecisionNoticeTarget(
        notificationID: UUID(), expectedCircleID: nil, decision: .declined
    )
    private static let newerApproval = CircleJoinDecisionNoticeTarget(
        notificationID: UUID(), expectedCircleID: circleID, decision: .approved
    )
    private static let olderDecisionDate = "2026-12-10T13:02:01.123456Z"

    static func run() async throws {
        try await revalidatesTheOriginalHistoricalDecision()
        try await rejectsSupersededSessionsAndFallbackErrors()
        print("Circle decision notices passed exact read-only revalidation, private room redaction, and session replacement checks.")
    }

    private static func revalidatesTheOriginalHistoricalDecision() async throws {
        let ownerID = UUID()
        let sessionID = UUID()
        let session = Session(ownerID: ownerID, sessionID: sessionID)
        let rotated = Session(ownerID: ownerID, sessionID: sessionID, revision: 2)
        let identity = EmailAuthService.recoveryIdentity(session)
        let gateway = ApprovalGateway.shared
        let visibleDecline = try receipt(olderDecline, canOpenRoom: true)
        let redactedDecline = try receipt(olderDecline, canOpenRoom: false)
        gateway.reset(session: session, reply: .success(visibleDecline))
        gateway.beforeReply = { gateway.active = rotated }

        let visible = try await read(olderDecline, identity: identity)
        precondition(visible?.decision == .declined && visible?.decided_at == olderDecisionDate)
        precondition(visible?.notification_id == olderDecline.notificationID)
        precondition(visible?.circle_name == "Private Creator Circle" && visible?.circle_id == circleID)
        precondition(visible?.can_open_circle == true)

        gateway.reply = .success(redactedDecline)
        let revoked = try await read(olderDecline, identity: identity)
        precondition(revoked?.decision == .declined && revoked?.decided_at == olderDecisionDate)
        precondition(revoked?.notification_id == olderDecline.notificationID)
        precondition(revoked?.circle_name == nil && revoked?.circle_id == nil && revoked?.can_open_circle == false)

        gateway.reply = .success(Data("[]".utf8))
        let absent = try await read(olderDecline, identity: identity)
        precondition(absent == nil)

        gateway.reply = .success(try receipt(newerApproval, canOpenRoom: true))
        do {
            _ = try await read(olderDecline, identity: identity)
            preconditionFailure("A subsequent approval for the same room must not take over the previous notice.")
        } catch InAppNotificationsError.mismatchedResult {}

        precondition(gateway.requests.count == 4)
        precondition(gateway.requests.map(\.accessToken) == [session.accessToken, rotated.accessToken, rotated.accessToken, rotated.accessToken])
        precondition(gateway.requests.allSatisfy { request in
            request.name == "get_my_creator_circle_join_decision_notice"
                && request.fields == ["p_notification_id": olderDecline.notificationID.uuidString]
        })
    }

    private static func rejectsSupersededSessionsAndFallbackErrors() async throws {
        let ownerID = UUID()
        let session = Session(ownerID: ownerID, sessionID: UUID())
        let replacement = Session(ownerID: ownerID, sessionID: UUID())
        let identity = EmailAuthService.recoveryIdentity(session)
        let gateway = ApprovalGateway.shared
        let visible = try receipt(newerApproval, canOpenRoom: true)

        gateway.reset(session: replacement, reply: .success(visible))
        await expectOwnerChanged(newerApproval, identity: identity)
        precondition(gateway.requests.isEmpty)

        gateway.reset(session: session, reply: .success(visible))
        gateway.onPinnedClient = { gateway.active = replacement }
        await expectOwnerChanged(newerApproval, identity: identity)
        precondition(gateway.requests.isEmpty)

        gateway.reset(session: session, reply: .success(visible))
        gateway.beforeReply = { gateway.active = replacement }
        await expectOwnerChanged(newerApproval, identity: identity)
        precondition(gateway.requests.count == 1)

        let unsupported = PostgrestError(code: "PGRST202")
        gateway.reset(session: session, reply: .failure(unsupported))
        do {
            _ = try await read(newerApproval, identity: identity)
            preconditionFailure("A current session must receive the compatibility error.")
        } catch let error as PostgrestError {
            precondition(error.code == unsupported.code)
        }

        gateway.reset(session: session, reply: .failure(unsupported))
        gateway.beforeReply = { gateway.active = replacement }
        await expectOwnerChanged(newerApproval, identity: identity)
        precondition(gateway.requests.count == 1, "A stale compatibility error must never authorize a fallback.")
    }

    private static func read(
        _ target: CircleJoinDecisionNoticeTarget, identity: EmailRecoverySessionPolicy.Identity
    ) async throws -> CircleJoinDecisionNoticeRecord? {
        try await InAppNotificationsService.circleJoinDecisionNoticeRecord(target: target, expectedSession: identity)
    }

    private static func expectOwnerChanged(
        _ target: CircleJoinDecisionNoticeTarget, identity: EmailRecoverySessionPolicy.Identity
    ) async {
        do {
            _ = try await read(target, identity: identity)
            preconditionFailure("A decision unexpectedly returned across sign-ins.")
        } catch InAppNotificationsError.ownerChanged {} catch {
            preconditionFailure("An error from a replaced session must be rejected before fallback or publication.")
        }
    }

    private static func receipt(_ target: CircleJoinDecisionNoticeTarget, canOpenRoom: Bool) throws -> Data {
        var row: [String: Any] = [
            "notification_id": target.notificationID.uuidString,
            "decision": target.decision.rawValue,
            "decided_at": target.decision == .declined ? olderDecisionDate : "2026-12-11T13:02:01Z",
            "can_open_circle": canOpenRoom,
        ]
        if canOpenRoom {
            row["circle_id"] = circleID.uuidString
            row["circle_name"] = "Private Creator Circle"
        }
        return try JSONSerialization.data(withJSONObject: [row])
    }
}
