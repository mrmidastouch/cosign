import Foundation

private struct Session {
    struct User { let id: UUID }

    let user: User
    let accessToken: String
}

private struct PostgrestError: Error { let code: String }

@MainActor private enum EmailAuthService {
    // Insert production recoveryIdentity.
}

@MainActor private enum CreatorSafetyReportReviewService {
    // Insert production evidence methods.
}

@MainActor private enum CosignBackend {
    static var transport: EvidenceTransport?

    static var client: SupabaseClient { get throws { SupabaseClient(accessToken: nil) } }

    static func client(accessToken: String) throws -> SupabaseClient {
        SupabaseClient(accessToken: accessToken)
    }
}

@MainActor private struct SupabaseClient {
    @MainActor struct Auth {
        var currentSession: Session? { CosignBackend.transport?.activeSession }
        var session: Session {
            get async throws {
                guard let currentSession else { throw URLError(.userAuthenticationRequired) }
                return currentSession
            }
        }
    }

    @MainActor struct Procedure {
        struct Response<Value> { let value: Value }

        let dispatch: EvidenceTransport.Dispatch

        func execute<Value: Decodable>() async throws -> Response<Value> {
            let transport = CosignBackend.transport!
            transport.dispatches.append(dispatch)
            transport.afterDispatch?()
            let data = try transport.result.get()
            return Response(value: try JSONDecoder().decode(Value.self, from: data))
        }
    }

    let accessToken: String?
    var auth: Auth { Auth() }

    func rpc(_ name: String, params: CreatorSafetyReportEvidenceParameters) -> Procedure {
        let parameters = try! JSONDecoder().decode([String: UUID].self, from: JSONEncoder().encode(params))
        return Procedure(dispatch: .init(name: name, token: accessToken, parameters: parameters))
    }
}

@MainActor private final class EvidenceTransport {
    struct Dispatch: Equatable {
        let name: String
        let token: String?
        let parameters: [String: UUID]
    }

    let ownerID = UUID()
    let sessionID = UUID()
    let reportID = UUID()
    let profileID = UUID()
    var activeSession: Session?
    var afterDispatch: (() -> Void)?
    var dispatches: [Dispatch] = []
    var result: Result<Data, PostgrestError> = .success(Data("[]".utf8))

    init() {
        activeSession = session()
        CosignBackend.transport = self
    }

    func session(owner: UUID? = nil, assurance: String = "aal2", identifier: String? = nil, issueTime: Int = 1) -> Session {
        let payload: [String: Any] = ["aal": assurance, "session_id": identifier ?? sessionID.uuidString, "iat": issueTime]
        let segment = try! JSONSerialization.data(withJSONObject: payload).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
        return Session(user: .init(id: owner ?? ownerID), accessToken: "eyJ0eXAiOiJKV1QifQ.\(segment).synthetic")
    }

    var target: CreatorSafetyReportContent {
        .init(report_id: reportID, content_kind: .profile, content_id: profileID, context_id: nil, content_version: nil)
    }

    func profile(
        report: UUID? = nil, profile: UUID? = nil, kind: String = "creator",
        name: String = "Public name", updated: Bool = true
    ) -> [String: Any] {
        [
            "report_id": (report ?? reportID).uuidString,
            "profile_id": (profile ?? profileID).uuidString,
            "profile_kind": kind,
            "display_name": name,
            "handle": "public_handle",
            "bio": kind == "creator" ? "Public biography" : NSNull(),
            "updated_since_report": updated,
            "owner_user_id": UUID().uuidString,
            "private_email": "private@example.test",
            "review_note": "Internal note",
        ]
    }

    func rows(_ rows: [[String: Any]]) throws {
        result = .success(try JSONSerialization.data(withJSONObject: rows))
    }
}

@main @MainActor private enum CreatorSafetyReportEvidenceTests {
    static func main() async throws {
        try await verifyProfileShape()
        try await verifyInvalidResultsAndAvailability()
        try await verifyAssuranceAndSessionBoundaries()
        try await verifyExistingEvidenceRoutes()
        print("Staff evidence service passed exact report routing, AAL2 and session fencing, and public profile response validation.")
    }

    private static func verifyProfileShape() async throws {
        let presentation = CreatorSafetyReportContent.Kind.profile.evidencePresentation
        precondition(presentation == ("Current public profile", "Read current profile", "profileEvidence"))
        for (kind, changed) in [("creator", true), ("brand", false)] {
            let transport = EvidenceTransport()
            try transport.rows([transport.profile(kind: kind, updated: changed)])
            guard case .profile(let evidence)? = try await read(transport) else {
                preconditionFailure("The profile RPC should yield public profile evidence")
            }
            precondition(evidence.report_id == transport.reportID && evidence.profile_id == transport.profileID)
            precondition(evidence.profile_kind.rawValue == kind && evidence.updated_since_report == changed)
            precondition(evidence.profile_kind.title == (kind == "creator" ? "Creator" : "Brand"))
            precondition(evidence.display_name == "Public name" && evidence.handle == "public_handle")
            precondition(evidence.bio == (kind == "creator" ? "Public biography" : nil))
            let fields = Set(Mirror(reflecting: evidence).children.compactMap(\.label))
            precondition(fields == ["report_id", "profile_id", "profile_kind", "display_name", "handle", "bio", "updated_since_report"])
            verifyDispatch(transport, route: "profile")
        }
    }

    private static func verifyInvalidResultsAndAvailability() async throws {
        let transport = EvidenceTransport()
        let row = transport.profile()
        for rows in [[row, row], [transport.profile(report: UUID())], [transport.profile(profile: UUID())],
                     [transport.profile(name: " ")], [transport.profile(name: String(repeating: "a", count: 121))]] {
            try transport.rows(rows)
            try await expect(.invalidResult, from: transport)
        }
        try transport.rows([])
        let absent = try await read(transport)
        precondition(absent == nil)
        transport.result = .failure(.init(code: "PGRST202"))
        let absentEndpoint = try await read(transport)
        precondition(absentEndpoint == nil)
        transport.result = .failure(.init(code: "42501"))
        try await expect(.unavailable, from: transport)

        transport.dispatches = []
        let malformed = CreatorSafetyReportContent(
            report_id: transport.reportID, content_kind: .profile, content_id: transport.profileID,
            context_id: UUID(), content_version: 2
        )
        try await expect(.invalidInput, from: transport, target: malformed)
        precondition(transport.dispatches.isEmpty)
    }

    private static func verifyAssuranceAndSessionBoundaries() async throws {
        let transport = EvidenceTransport()
        try transport.rows([transport.profile()])
        transport.activeSession = transport.session(assurance: "aal1")
        try await expect(.unavailable, from: transport)
        transport.activeSession = transport.session(identifier: "not-a-session-uuid")
        try await expect(.actorChanged, from: transport)
        transport.activeSession = transport.session(owner: UUID())
        try await expect(.actorChanged, from: transport)
        precondition(transport.dispatches.isEmpty)

        for replacement in [transport.session(owner: UUID()), transport.session(assurance: "aal1"),
                            transport.session(identifier: UUID().uuidString), nil] {
            for missingEndpoint in [false, true] {
                transport.activeSession = transport.session()
                transport.dispatches = []
                if missingEndpoint { transport.result = .failure(.init(code: "PGRST202")) }
                else { try transport.rows([transport.profile()]) }
                transport.afterDispatch = { [weak transport] in transport?.activeSession = replacement }
                let initiatingToken = transport.activeSession?.accessToken
                try await expect(.actorChanged, from: transport)
                verifyDispatch(transport, route: "profile", initiatingToken: initiatingToken)
            }
        }

        transport.activeSession = transport.session()
        transport.dispatches = []
        let initiatingToken = transport.activeSession?.accessToken
        let refreshed = transport.session(issueTime: 2)
        precondition(refreshed.accessToken != initiatingToken)
        transport.afterDispatch = { [weak transport] in transport?.activeSession = refreshed }
        try transport.rows([transport.profile()])
        guard case .profile? = try await read(transport) else {
            preconditionFailure("Refresh in the same Auth session must preserve evidence access")
        }
        verifyDispatch(transport, route: "profile", initiatingToken: initiatingToken)
    }

    private static func verifyExistingEvidenceRoutes() async throws {
        let transport = EvidenceTransport()
        let campaignID = UUID()
        precondition(CreatorSafetyReportContent.Kind.campaign.evidencePresentation ==
                     ("Reported brief", "Read reported brief", "campaignEvidence"))
        let campaign = CreatorSafetyReportContent(
            report_id: transport.reportID, content_kind: .campaign, content_id: campaignID,
            context_id: nil, content_version: 4
        )
        try transport.rows([[
            "report_id": transport.reportID.uuidString, "campaign_id": campaignID.uuidString,
            "published_version": 4, "title": "Reported title", "brief": "Reported signed-off brief",
        ]])
        guard case .campaign(let brief)? = try await read(transport, target: campaign) else {
            preconditionFailure("The campaign RPC should yield the reported version")
        }
        precondition(brief.published_version == 4 && brief.brief == "Reported signed-off brief")
        verifyDispatch(transport, route: "campaign")

        for kind: CreatorSafetyReportContent.Kind in [.dealMessage, .campaignMessage, .friendMessage] {
            precondition(kind.evidencePresentation == ("Reported message", "Read reported message", "messageEvidence"))
            transport.dispatches = []
            let messageID = UUID()
            let conversationID = UUID()
            let message = CreatorSafetyReportContent(
                report_id: transport.reportID, content_kind: kind, content_id: messageID,
                context_id: conversationID, content_version: nil
            )
            try transport.rows([[
                "report_id": transport.reportID.uuidString, "content_kind": kind.rawValue,
                "content_id": messageID.uuidString, "context_id": conversationID.uuidString, "body": "Reported message",
            ]])
            guard case .message(let evidence)? = try await read(transport, target: message) else {
                preconditionFailure("The message RPC should yield the exact reported message")
            }
            precondition(evidence.context_id == conversationID && evidence.content_id == messageID && evidence.body == "Reported message")
            verifyDispatch(transport, route: "message")
        }
    }

    private static func read(
        _ transport: EvidenceTransport, target: CreatorSafetyReportContent? = nil
    ) async throws -> CreatorSafetyReportEvidence? {
        try await CreatorSafetyReportReviewService.evidence(for: target ?? transport.target, expectedOwnerID: transport.ownerID)
    }

    private static func expect(
        _ expected: CreatorSafetyReportReviewError, from transport: EvidenceTransport, target: CreatorSafetyReportContent? = nil
    ) async throws {
        do {
            _ = try await read(transport, target: target)
            preconditionFailure("Expected evidence request to fail with \(expected)")
        } catch let error as CreatorSafetyReportReviewError {
            precondition(error == expected)
        }
    }

    private static func verifyDispatch(_ transport: EvidenceTransport, route: String, initiatingToken: String? = nil) {
        precondition(transport.dispatches == [
            .init(name: "get_staff_safety_report_\(route)_evidence",
                  token: initiatingToken ?? transport.activeSession?.accessToken,
                  parameters: ["p_report_id": transport.reportID]),
        ])
    }
}
