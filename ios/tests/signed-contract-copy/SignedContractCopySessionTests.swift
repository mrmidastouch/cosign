import Foundation

// In-memory transport for the extracted production copy and deliverable title readers.
struct Session: Sendable {
    struct User: Sendable { let id: UUID }
    let user: User
    let accessToken: String

    init(ownerID: UUID, sessionID: UUID?, revision: Int = 1) throws {
        user = User(id: ownerID)
        var claims = ["revision": String(revision)]
        claims["session_id"] = sessionID?.uuidString
        let payload = try JSONEncoder().encode(claims).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        accessToken = "fixture.\(payload).fixture"
    }
}

struct PostgrestError: Error { let code: String }

private enum CopyRPC: String {
    case copy = "get_signed_deal_contract_copy"
    case legacy = "get_signed_deal_contract_record"
    case titles = "list_deal_deliverables"
}

private struct CopyInvocation: Equatable {
    let name: CopyRPC
    let dealID: UUID
    let version: Int?
    let bearer: String
}

private enum AuthChange {
    case stable
    case replace(Session?)

    func apply(to gateway: CopyGateway) {
        if case let .replace(session) = self { gateway.active = session }
    }
}

private struct CopyResponse {
    let result: Result<Data, PostgrestError>
    var beforeResponse: AuthChange = .stable

    init(_ data: Data, beforeResponse: AuthChange = .stable) {
        self.result = .success(data)
        self.beforeResponse = beforeResponse
    }

    init(error code: String, beforeResponse: AuthChange = .stable) {
        self.result = .failure(.init(code: code))
        self.beforeResponse = beforeResponse
    }
}

private final class CopyGateway: @unchecked Sendable {
    // The scenarios are serial, and all hooks run within one service call.
    static let shared = CopyGateway()
    var active: Session?
    var whenPinned: AuthChange = .stable
    var responses: [CopyResponse] = []
    var invocations: [CopyInvocation] = []

    func reset(_ session: Session?, responses: [CopyResponse], whenPinned: AuthChange = .stable) {
        active = session
        self.responses = responses
        self.whenPinned = whenPinned
        invocations.removeAll()
    }
}

struct CopyFakeAuth {
    var currentSession: Session? { CopyGateway.shared.active }
    var session: Session {
        get async throws {
            guard let currentSession else { throw SignedDealContractCopyError.accountChanged }
            return currentSession
        }
    }
}

struct CopyRPCResult<Value: Decodable> {
    let value: Value
}

struct CopyRequest {
    fileprivate let invocation: CopyInvocation

    func execute<Value: Decodable>() async throws -> CopyRPCResult<Value> {
        let gateway = CopyGateway.shared
        gateway.invocations.append(invocation)
        precondition(!gateway.responses.isEmpty, "Unexpected read: \(invocation.name)")
        let response = gateway.responses.removeFirst()
        await Task.yield()
        response.beforeResponse.apply(to: gateway)
        return try .init(value: JSONDecoder().decode(Value.self, from: response.result.get()))
    }
}

struct SupabaseClient {
    let accessToken: String?
    var auth: CopyFakeAuth { CopyFakeAuth() }

    func rpc<Parameters: Encodable>(_ name: String, params: Parameters) throws -> CopyRequest {
        let parameters = try JSONEncoder().encode(params)
        guard let route = CopyRPC(rawValue: name), let accessToken,
              let fields = try JSONSerialization.jsonObject(with: parameters) as? [String: Any],
              Set(fields.keys) == (route == .copy ? ["p_deal_id", "p_contract_version"] : ["p_deal_id"]),
              let deal = (fields["p_deal_id"] as? String).flatMap(UUID.init(uuidString:)) else {
            preconditionFailure("Signed copy tried an unpinned or unexpected RPC: \(name)")
        }
        return CopyRequest(invocation: .init(name: route, dealID: deal, version: fields["p_contract_version"] as? Int,
                                             bearer: accessToken))
    }
}

enum CosignBackend {
    static var client: SupabaseClient {
        get throws { SupabaseClient(accessToken: nil) }
    }

    static func client(accessToken: String) throws -> SupabaseClient {
        let gateway = CopyGateway.shared
        gateway.whenPinned.apply(to: gateway)
        return SupabaseClient(accessToken: accessToken)
    }
}

enum SignedContractCopySessionTests {
    static func run(record: SignedDealContractRecord, deliverableID: UUID) async throws {
        let ownerID = UUID()
        let sessionID = UUID()
        let first = try Session(ownerID: ownerID, sessionID: sessionID)
        let rotated = try Session(ownerID: ownerID, sessionID: sessionID, revision: 2)
        let replacement = try Session(ownerID: ownerID, sessionID: UUID())
        let noClaim = try Session(ownerID: ownerID, sessionID: nil)
        let captured = EmailAuthService.recoveryIdentity(first)
        precondition(captured.sessionID == sessionID && first.accessToken != rotated.accessToken)

        let encodedRecord = wireRecord(record)
        let title = "Pinned agreement deliverable"
        let assignment: [String: Any] = ["deliverable_id": deliverableID.uuidString, "title": title]
        let legacyTitle = assignment.merging(["item_position": 1, "state": "not_started", "current_version": 0]) { left, _ in left }
        let copyData = try JSONSerialization.data(withJSONObject: ["record": encodedRecord, "assigned_deliverables": [assignment]])
        let legacyData = try JSONSerialization.data(withJSONObject: [encodedRecord])
        let titlesData = try JSONSerialization.data(withJSONObject: [legacyTitle])

        func invocation(_ route: CopyRPC, token: Session) -> CopyInvocation {
            .init(name: route, dealID: record.deal_id, version: route == .copy ? record.contract_version : nil,
                  bearer: token.accessToken)
        }

        let gateway = CopyGateway.shared
        gateway.reset(first, responses: [CopyResponse(copyData, beforeResponse: .replace(rotated))])
        let modern = try await load(record, session: captured)
        precondition(modern.record.sharingEvidence == record.sharingEvidence && modern.deliverableTitles == [deliverableID: title])
        precondition(gateway.invocations == [invocation(.copy, token: first)])

        gateway.reset(first, responses: [CopyResponse(error: "PGRST202", beforeResponse: .replace(rotated)),
                                         CopyResponse(legacyData), CopyResponse(titlesData)])
        let legacy = try await load(record, session: captured)
        precondition(legacy.record.sharingEvidence == record.sharingEvidence && legacy.deliverableTitles == [deliverableID: title])
        precondition(gateway.invocations == [invocation(.copy, token: first), invocation(.legacy, token: first),
                                            invocation(.titles, token: rotated)])

        for session in [replacement, noClaim, nil] {
            gateway.reset(session, responses: [])
            try await rejectsChangedSession(record, session: captured)
            precondition(gateway.invocations.isEmpty)
        }
        gateway.reset(noClaim, responses: [])
        try await rejectsChangedSession(record, session: EmailAuthService.recoveryIdentity(noClaim))
        precondition(gateway.invocations.isEmpty)

        gateway.reset(first, responses: [], whenPinned: .replace(replacement))
        try await rejectsChangedSession(record, session: captured)
        precondition(gateway.invocations.isEmpty)

        for reply in [CopyResponse(copyData, beforeResponse: .replace(replacement)),
                      CopyResponse(error: "PGRST202", beforeResponse: .replace(replacement)),
                      CopyResponse(error: "42501", beforeResponse: .replace(replacement))] {
            gateway.reset(first, responses: [reply])
            try await rejectsChangedSession(record, session: captured)
            precondition(gateway.invocations == [invocation(.copy, token: first)])
        }

        for reply in [CopyResponse(legacyData, beforeResponse: .replace(replacement)),
                      CopyResponse(error: "42501", beforeResponse: .replace(replacement))] {
            gateway.reset(first, responses: [CopyResponse(error: "PGRST202"), reply])
            try await rejectsChangedSession(record, session: captured)
            precondition(gateway.invocations == [invocation(.copy, token: first), invocation(.legacy, token: first)])
        }

        for reply in [CopyResponse(titlesData, beforeResponse: .replace(replacement)),
                      CopyResponse(error: "42501", beforeResponse: .replace(replacement))] {
            gateway.reset(first, responses: [CopyResponse(error: "PGRST202"), CopyResponse(legacyData), reply])
            try await rejectsChangedSession(record, session: captured)
            precondition(gateway.invocations == [.copy, .legacy, .titles].map { invocation($0, token: first) })
        }

        var newerRecord = encodedRecord
        newerRecord["contract_version"] = record.contract_version + 1
        let newer = try JSONSerialization.data(withJSONObject: ["record": newerRecord, "assigned_deliverables": [assignment]])
        gateway.reset(first, responses: [CopyResponse(newer)])
        do {
            _ = try await load(record, session: captured)
            preconditionFailure("A newer signed agreement must not replace the requested version.")
        } catch SignedDealContractCopyError.invalidRecord {}
        precondition(gateway.invocations == [invocation(.copy, token: first)])

        gateway.reset(noClaim, responses: [CopyResponse(titlesData)])
        let ownerScoped = try await DealDeliverablesService.listTitles(dealID: record.deal_id, expectedUserID: ownerID)
        precondition(ownerScoped.map(\.title) == [title] && gateway.invocations == [invocation(.titles, token: noClaim)])
        print("Signed agreement copy RPCs passed exact version, session and legacy deliverable title checks.")
    }

    private static func load(
        _ record: SignedDealContractRecord, session: EmailRecoverySessionPolicy.Identity
    ) async throws -> (record: SignedDealContractRecord, deliverableTitles: [UUID: String]) {
        try await SignedDealContractRecordService.load(
            dealID: record.deal_id, expectedVersion: record.contract_version, expectedSession: session
        )
    }

    private static func rejectsChangedSession(
        _ record: SignedDealContractRecord, session: EmailRecoverySessionPolicy.Identity
    ) async throws {
        do {
            _ = try await load(record, session: session)
            preconditionFailure("A signed agreement response returned after its Auth session was replaced.")
        } catch SignedDealContractCopyError.accountChanged {
            return
        } catch DealDeliverablesError.ownerChanged {
            return
        }
    }

    private static func wireRecord(_ record: SignedDealContractRecord) -> [String: Any] {
        [
            "deal_id": record.deal_id.uuidString, "contract_version": record.contract_version,
            "contract_state": record.contract_state, "deal_stage": record.deal_stage,
            "signing_policy_version": record.signing_policy_version, "legal_template_version": record.legal_template_version,
            "legal_template": record.legal_template, "legal_template_sha256": record.legal_template_sha256,
            "consent_statement": record.consent_statement, "consent_statement_sha256": record.consent_statement_sha256,
            "commercial_terms_json": record.commercial_terms_json, "terms_sha256": record.terms_sha256,
            "brand_signature_kind": record.brand_signature_kind, "brand_signature_value": record.brand_signature_value,
            "brand_signature_sha256": record.brand_signature_sha256, "brand_signed_at": record.brand_signed_at,
            "creator_signature_kind": record.creator_signature_kind, "creator_signature_value": record.creator_signature_value,
            "creator_signature_sha256": record.creator_signature_sha256, "creator_signed_at": record.creator_signed_at,
        ]
    }
}
