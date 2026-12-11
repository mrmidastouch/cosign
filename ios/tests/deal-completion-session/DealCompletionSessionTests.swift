import Foundation
import Synchronization

// Insert production declarations.

struct Session: Sendable {
    struct User: Sendable { let id: UUID }
    let user: User
    let accessToken: String
}

private let owner = UUID(uuidString: "dc510000-0000-4000-8000-000000000001")!
private let originalSessionID = UUID(uuidString: "dc510000-0000-4000-8000-000000000002")!
private let newSessionID = UUID(uuidString: "dc510000-0000-4000-8000-000000000003")!
private let dealID = UUID(uuidString: "dc510000-0000-4000-8000-000000000004")!
private let workspaceID = UUID(uuidString: "dc510000-0000-4000-8000-000000000005")!
private let requestID = UUID(uuidString: "dc510000-0000-4000-8000-000000000006")!
private let obligationID = UUID(uuidString: "dc510000-0000-4000-8000-000000000007")!
private let contractVersion = 4

private func session(id: UUID? = originalSessionID, revision: Int = 1) -> Session {
    var claims: [String: Any] = ["revision": revision]
    if let id { claims["session_id"] = id.uuidString }
    let data = try! JSONSerialization.data(withJSONObject: claims, options: .sortedKeys)
    let payload = data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return Session(user: .init(id: owner), accessToken: "fixture.\(payload).signature")
}

private enum FixtureError: Error, Equatable {
    case signedOut
    case serverRejected
    case assertion(String)
}

private enum SessionChange: Sendable {
    case unchanged
    case replace(Session?)

    func apply(to active: inout Session?) {
        if case .replace(let session) = self { active = session }
    }
}

private struct Call: Sendable {
    let rpc: String
    let bearer: String?
    let parameters: Data
}

private struct Transport: Sendable {
    var active: Session? = session()
    var whenClientCreated = SessionChange.unchanged
    var beforeReply = SessionChange.unchanged
    var response = Data("[]".utf8)
    var responseError: FixtureError? = nil
    var calls: [Call] = []
}

private let transport = Mutex(Transport())

private enum EmailAuthService {
    // Insert production recoveryIdentity.
}

private struct SupabaseClient {
    struct Auth {
        var currentSession: Session? { transport.withLock { $0.active } }

        var session: Session {
            get async throws {
                guard let currentSession else { throw FixtureError.signedOut }
                return currentSession
            }
        }
    }

    struct Query {
        struct Response<Value> { let value: Value }
        fileprivate let call: Call

        func execute<Value: Decodable>() async throws -> Response<Value> {
            transport.withLock { $0.calls.append(call) }
            await Task.yield()
            let data = try transport.withLock { state in
                state.beforeReply.apply(to: &state.active)
                if let error = state.responseError { throw error }
                return state.response
            }
            return Response(value: try JSONDecoder().decode(Value.self, from: data))
        }
    }

    let bearer: String?
    let auth = Auth()

    func rpc<Parameters: Encodable>(_ name: String, params: Parameters) throws -> Query {
        Query(call: .init(rpc: name, bearer: bearer, parameters: try JSONEncoder().encode(params)))
    }
}

private enum CosignBackend {
    static var client: SupabaseClient { get throws { SupabaseClient(bearer: nil) } }

    static func client(accessToken: String) throws -> SupabaseClient {
        transport.withLock { state in state.whenClientCreated.apply(to: &state.active) }
        return SupabaseClient(bearer: accessToken)
    }
}

private enum Party: CaseIterable {
    case creator, brand

    var workspace: UUID? { self == .brand ? workspaceID : nil }
    var operation: DealCompletionOperation { self == .brand ? .approveCompletion : .markComplete }
    var currentStage: CosignDealStage { self == .brand ? .creatorMarkedComplete : .inProgress }
    var resultingStage: CosignDealStage { self == .brand ? .paymentDue : .creatorMarkedComplete }
    var obligation: UUID? { self == .brand ? obligationID : nil }
}

private enum Route: CaseIterable {
    case status, receipt, submit

    var rpc: String {
        switch self {
        case .status: "get_my_deal_completion_status"
        case .receipt: "get_my_deal_completion_receipt"
        case .submit: "submit_my_deal_completion_action"
        }
    }
}

private struct CompletionCall: CustomStringConvertible {
    let party: Party
    let route: Route

    var description: String { "\(party) \(route)" }

    var responseRow: [String: Any] {
        if route == .status {
            var row: [String: Any] = [
                "deal_id": dealID.uuidString,
                "deal_stage": party.currentStage.rawValue,
                "contract_version": contractVersion,
                "deliverables_approved": true,
                "can_submit": true,
            ]
            row["workspace_id"] = party.workspace?.uuidString
            return row
        }
        var row: [String: Any] = [
            "deal_id": dealID.uuidString,
            "operation": party.operation.rawValue,
            "request_id": requestID.uuidString,
            "contract_version": contractVersion,
            "resulting_stage": party.resultingStage.rawValue,
            // A receipt still reports the recorded result after the deal advances.
            "current_stage": route == .receipt ? CosignDealStage.completed.rawValue : party.resultingStage.rawValue,
        ]
        row["obligation_id"] = party.obligation?.uuidString
        return row
    }

    func call(expected identity: EmailRecoverySessionPolicy.Identity) async throws -> Bool {
        let result: DealCompletionResult?
        switch route {
        case .status:
            let status = try await DealPaymentsService.completionStatus(
                dealID: dealID, workspaceID: party.workspace, expectedOwnerID: owner, expectedSession: identity
            )
            return status.deal_id == dealID && status.workspace_id == party.workspace
                && status.operation == party.operation && status.deal_stage == party.currentStage
                && status.contract_version == contractVersion && status.deliverables_approved && status.can_submit
        case .receipt:
            result = try await DealPaymentsService.completionReceipt(
                dealID: dealID, operation: party.operation, expectedContractVersion: contractVersion,
                requestID: requestID, expectedOwnerID: owner, expectedSession: identity
            )
        case .submit:
            result = try await DealPaymentsService.submitCompletion(
                dealID: dealID, operation: party.operation, expectedContractVersion: contractVersion,
                requestID: requestID, expectedOwnerID: owner, expectedSession: identity
            )
        }
        guard let result else { return false }
        return result.deal_id == dealID && result.operation == party.operation && result.request_id == requestID
            && result.contract_version == contractVersion && result.resulting_stage == party.resultingStage
            && result.current_stage == (route == .receipt ? .completed : party.resultingStage)
            && result.obligation_id == party.obligation && result.payment_blocker == nil
    }

    func checkDispatch(bearer: String, scenario: String) throws {
        let calls = transport.withLock { $0.calls }
        try check(calls.count == 1, "\(self) \(scenario): expected exactly one RPC")
        let call = calls[0]
        try check(call.rpc == route.rpc && call.bearer == bearer, "\(self) \(scenario): wrong RPC or bearer")
        var expected: [String: Any] = ["p_deal_id": dealID.uuidString]
        if route == .status {
            expected["p_workspace_id"] = party.workspace?.uuidString
        } else {
            expected["p_operation"] = party.operation.rawValue
            expected["p_request_id"] = requestID.uuidString
            expected["p_expected_contract_version"] = contractVersion
        }
        let actual = try JSONSerialization.jsonObject(with: call.parameters) as? NSDictionary
        try check(actual == expected as NSDictionary, "\(self) \(scenario): wrong RPC payload")
    }
}

private func check(_ condition: Bool, _ message: String) throws {
    guard condition else { throw FixtureError.assertion(message) }
}

private func expectError(
    _ expected: DealPaymentsServiceError, from call: CompletionCall,
    identity: EmailRecoverySessionPolicy.Identity, scenario: String
) async throws {
    do {
        _ = try await call.call(expected: identity)
        throw FixtureError.assertion("\(call) \(scenario): returned a result")
    } catch let error as DealPaymentsServiceError {
        try check(error == expected, "\(call) \(scenario): expected \(expected), got \(error)")
    }
}

@main
private enum DealCompletionSessionTests {
    static func main() async {
        do {
            try await run()
            print("Creator and Brand completion status, exact receipt, and submission session tests passed.")
        } catch {
            print("Completion session tests failed: \(error)")
            exit(EXIT_FAILURE)
        }
    }

    static func run() async throws {
        let original = session()
        let rotated = session(revision: 2)
        let replacement = session(id: newSessionID)
        let identity = EmailAuthService.recoveryIdentity(original)
        try check(identity.sessionID == originalSessionID, "fixture must carry the original session")
        try check(identity == EmailAuthService.recoveryIdentity(rotated)
                  && original.accessToken != rotated.accessToken, "fixture must rotate the token within one session")

        for party in Party.allCases {
            for route in Route.allCases {
                let operation = CompletionCall(party: party, route: route)
                let response = try JSONSerialization.data(withJSONObject: [operation.responseRow])
                for (scenario, active, client, reply) in [
                    ("stable", original, SessionChange.unchanged, SessionChange.unchanged),
                    ("rotation before capture", rotated, .unchanged, .unchanged),
                    ("rotation during client creation", original, .replace(rotated), .unchanged),
                    ("rotation before reply", original, .unchanged, .replace(rotated)),
                ] {
                    transport.withLock { $0 = Transport(
                        active: active, whenClientCreated: client, beforeReply: reply, response: response
                    ) }
                    try check(try await operation.call(expected: identity), "\(operation) \(scenario): wrong result")
                    try operation.checkDispatch(bearer: active.accessToken, scenario: scenario)
                }
                for (scenario, active, client) in [
                    ("re-login before capture", replacement, SessionChange.unchanged),
                    ("missing session claim", session(id: nil), .unchanged),
                    ("re-login during client creation", original, .replace(replacement)),
                ] {
                    transport.withLock { $0 = Transport(
                        active: active, whenClientCreated: client, response: response
                    ) }
                    try await expectError(.ownerChanged, from: operation, identity: identity, scenario: scenario)
                    try check(transport.withLock { $0.calls.isEmpty }, "\(operation) \(scenario): dispatched")
                }
                for error in [nil, FixtureError.serverRejected] {
                    let scenario = error == nil ? "late successful reply" : "late server error"
                    transport.withLock { $0 = Transport(
                        beforeReply: .replace(replacement), response: response, responseError: error
                    ) }
                    try await expectError(.ownerChanged, from: operation, identity: identity, scenario: scenario)
                    try operation.checkDispatch(bearer: original.accessToken, scenario: scenario)
                }
                transport.withLock { $0 = Transport(responseError: .serverRejected) }
                do {
                    _ = try await operation.call(expected: identity)
                    throw FixtureError.assertion("\(operation): swallowed a current server error")
                } catch FixtureError.serverRejected {
                    try operation.checkDispatch(bearer: original.accessToken, scenario: "server error in original session")
                }
            }
        }

        let brandReceipt = CompletionCall(party: .brand, route: .receipt)
        transport.withLock { $0 = Transport() }
        let foundAbsentReceipt = try await brandReceipt.call(expected: identity)
        try check(!foundAbsentReceipt, "empty receipt result was mistaken for a recorded approval")
        try brandReceipt.checkDispatch(bearer: original.accessToken, scenario: "absent receipt")

        let validReceipt = brandReceipt.responseRow
        for (field, value): (String, Any?) in [
            ("deal_id", workspaceID.uuidString),
            ("request_id", dealID.uuidString),
            ("operation", DealCompletionOperation.markComplete.rawValue),
            ("contract_version", contractVersion + 1),
            ("obligation_id", nil),
        ] {
            var receipt = validReceipt
            receipt[field] = value
            let response = try JSONSerialization.data(withJSONObject: [receipt])
            transport.withLock { $0 = Transport(response: response) }
            try await expectError(.mismatchedResult, from: brandReceipt, identity: identity, scenario: "bad receipt \(field)")
            try brandReceipt.checkDispatch(bearer: original.accessToken, scenario: "bad receipt \(field)")
        }

        let brandStatus = CompletionCall(party: .brand, route: .status)
        var wrongWorkspace = brandStatus.responseRow
        wrongWorkspace["workspace_id"] = dealID.uuidString
        let wrongWorkspaceResponse = try JSONSerialization.data(withJSONObject: [wrongWorkspace])
        transport.withLock { $0 = Transport(response: wrongWorkspaceResponse) }
        try await expectError(.mismatchedResult, from: brandStatus, identity: identity, scenario: "foreign workspace")
        try brandStatus.checkDispatch(bearer: original.accessToken, scenario: "foreign workspace")
    }
}
