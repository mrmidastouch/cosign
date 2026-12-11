import Foundation
import Synchronization

// Insert production declarations.

struct Session: Sendable {
    struct User: Sendable { let id: UUID }
    let user: User
    let accessToken: String
}

struct PostgrestError: Error, Equatable {
    let code: String?
    let message: String
}

private let owner = UUID(uuidString: "dd120000-0000-4000-8000-000000000001")!
private let originalSessionID = UUID(uuidString: "dd120000-0000-4000-8000-000000000002")!
private let replacementSessionID = UUID(uuidString: "dd120000-0000-4000-8000-000000000003")!
private let dealID = UUID(uuidString: "dd120000-0000-4000-8000-000000000004")!
private let deliverableID = UUID(uuidString: "dd120000-0000-4000-8000-000000000005")!
private let requestID = UUID(uuidString: "dd120000-0000-4000-8000-000000000006")!
private let link = "https://work.example/preview?v=3"
private let feedback = "Please use the footage from the approved brief."
private let version = 3

private func session(id: UUID? = originalSessionID, tokenRevision: Int = 1) -> Session {
    var claims: [String: Any] = ["revision": tokenRevision]
    if let id { claims["session_id"] = id.uuidString }
    let payload = try! JSONSerialization.data(withJSONObject: claims, options: .sortedKeys)
    let encoded = payload.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return Session(user: .init(id: owner), accessToken: "fixture.\(encoded).signature")
}

private enum SessionChange: Sendable {
    case unchanged
    case replace(Session?)

    func apply(to active: inout Session?) {
        if case .replace(let session) = self { active = session }
    }
}

struct Invocation: Sendable {
    let route: String
    let bearer: String?
    let arguments: Data
}

private struct Transport: Sendable {
    var active: Session? = session()
    var afterRequestClient = SessionChange.unchanged
    var beforeResponse = SessionChange.unchanged
    var response: Data? = nil
    var error: PostgrestError? = nil
    var invocations: [Invocation] = []
}

private let transport = Mutex(Transport())

private enum FixtureError: Error {
    case signedOut
    case missingResponse(String)
    case assertionFailed(String)
}

private enum EmailAuthService {
    // Insert production recoveryIdentity.
}

// This test does not read installment dates or construct payment plans.
private enum BrandContractInstallmentPlanRules {
    static func parseDate(_ value: String, timeZone: TimeZone) -> Date? {
        preconditionFailure("The deliverable session tests should only read mutation and receipt responses.")
    }
}

struct SupabaseClient {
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
        let invocation: Invocation

        func execute<Value: Decodable>() async throws -> Response<Value> {
            transport.withLock { $0.invocations.append(invocation) }
            await Task.yield()
            let response = try transport.withLock { state in
                state.beforeResponse.apply(to: &state.active)
                if let error = state.error { throw error }
                guard let response = state.response else { throw FixtureError.missingResponse(invocation.route) }
                return response
            }
            return Response(value: try JSONDecoder().decode(Value.self, from: response))
        }
    }

    let bearer: String?
    let auth = Auth()

    func rpc<Parameters: Encodable>(_ route: String, params: Parameters) throws -> Query {
        Query(invocation: .init(route: route, bearer: bearer, arguments: try JSONEncoder().encode(params)))
    }
}

private enum CosignBackend {
    static var client: SupabaseClient { get throws { SupabaseClient(bearer: nil) } }

    static func client(accessToken: String) throws -> SupabaseClient {
        transport.withLock { state in state.afterRequestClient.apply(to: &state.active) }
        return SupabaseClient(bearer: accessToken)
    }
}

private enum Action: CaseIterable {
    case submit, begin, revision, approve

    var mutationRoute: String {
        switch self {
        case .submit: "submit_deal_deliverable_link"
        case .begin: "begin_deal_deliverable_review"
        case .revision: "request_deal_deliverable_revision"
        case .approve: "approve_deal_deliverable"
        }
    }

    var reviewReceiptOperation: String? {
        switch self {
        case .submit: nil
        case .begin: "begin_review"
        case .revision: "request_revision"
        case .approve: "approve"
        }
    }

    var expectedResult: (state: DealDeliverableState, version: Int) {
        switch self {
        case .submit: (.resubmitted, version + 1)
        case .begin: (.inReview, version)
        case .revision: (.revisionRequested, version)
        case .approve: (.approved, version)
        }
    }

    var reviewAction: DealDeliverableReviewAction? {
        switch self {
        case .submit: nil
        case .begin: .begin
        case .revision: .revision
        case .approve: .approve
        }
    }
}

private struct Operation: CustomStringConvertible {
    let action: Action
    let isReceipt: Bool

    var description: String { "\(action) \(isReceipt ? "receipt" : "mutation")" }

    var route: String {
        guard isReceipt else { return action.mutationRoute }
        return action == .submit
            ? "has_my_deal_deliverable_submission_receipt"
            : "has_my_deal_deliverable_review_receipt"
    }

    func response(deliverable: UUID = deliverableID) throws -> Data {
        if isReceipt { return Data("true".utf8) }
        return try JSONSerialization.data(withJSONObject: [[
            "deliverable_id": deliverable.uuidString,
            "state": action.expectedResult.state.rawValue,
            "current_version": action.expectedResult.version,
        ]])
    }

    func call(expected session: EmailRecoverySessionPolicy.Identity) async throws -> Bool {
        let result: DealDeliverableMutationResult
        if let reviewAction = action.reviewAction {
            let attempt = DealDeliverableReviewAttempt(
                dealID: dealID, deliverableID: deliverableID, expectedVersion: version,
                requestID: requestID, action: reviewAction, feedback: action == .revision ? feedback : nil
            )
            if isReceipt {
                return try await DealDeliverablesService.hasReviewReceipt(
                    attempt, expectedUserID: owner, expectedSession: session
                )
            }
            result = try await DealDeliverablesService.performReview(
                attempt, expectedUserID: owner, expectedSession: session
            )
        } else {
            let attempt = DealDeliverableSubmissionAttempt(
                dealID: dealID, deliverableID: deliverableID, expectedVersion: version,
                requestID: requestID, url: link
            )
            if isReceipt {
                return try await DealDeliverablesService.hasSubmissionReceipt(
                    attempt, expectedUserID: owner, expectedSession: session
                )
            }
            result = try await DealDeliverablesService.submit(
                attempt, expectedUserID: owner, expectedSession: session
            )
        }
        return result.deliverable_id == deliverableID && result.state == action.expectedResult.state
            && result.current_version == action.expectedResult.version
    }

    func checkDispatch(bearer: String, scenario: String) throws {
        let calls = transport.withLock { $0.invocations }
        try check(calls.count == 1, "\(self) \(scenario): expected exactly one RPC")
        let call = calls[0]
        try check(call.route == route && call.bearer == bearer, "\(self) \(scenario): wrong RPC or bearer")
        var expected: [String: Any] = [
            "p_deal_id": dealID.uuidString,
            "p_deliverable_id": deliverableID.uuidString,
            "p_expected_version": version,
            "p_request_id": requestID.uuidString,
        ]
        if action == .submit { expected["p_url"] = link }
        if action == .revision { expected["p_feedback"] = feedback }
        if isReceipt, let operation = action.reviewReceiptOperation {
            expected["p_operation"] = operation
        }
        let actual = try JSONSerialization.jsonObject(with: call.arguments) as? NSDictionary
        try check(actual == expected as NSDictionary, "\(self) \(scenario): wrong RPC payload")
    }
}

private func check(_ condition: Bool, _ message: String) throws {
    guard condition else { throw FixtureError.assertionFailed(message) }
}

private func expectError(
    _ expected: DealDeliverablesError, operation: Operation,
    identity: EmailRecoverySessionPolicy.Identity, scenario: String
) async throws {
    do {
        _ = try await operation.call(expected: identity)
        throw FixtureError.assertionFailed("\(operation) \(scenario): returned a result")
    } catch let error as DealDeliverablesError {
        try check(error == expected, "\(operation) \(scenario): expected \(expected), got \(error)")
    }
}

@main
private enum DealDeliverablesSessionTests {
    static func main() async {
        do {
            try await run()
            print("Creator submission, Brand review, and exact deliverable receipt session tests passed.")
        } catch {
            print("Deliverable session tests failed: \(error)")
            exit(EXIT_FAILURE)
        }
    }

    static func run() async throws {
        let original = session()
        let rotated = session(tokenRevision: 2)
        let replacement = session(id: replacementSessionID)
        let missingID = session(id: nil)
        let identity = EmailAuthService.recoveryIdentity(original)
        try check(identity.sessionID == originalSessionID, "fixture must carry a valid session identifier")
        try check(original.accessToken != rotated.accessToken
                  && identity == EmailAuthService.recoveryIdentity(rotated), "fixture must rotate the bearer within one session")
        let serverError = PostgrestError(code: "40001", message: "fixture version changed")
        let missingReceiptRPC = PostgrestError(code: "PGRST202", message: "fixture receipt function unavailable")

        for action in Action.allCases {
            for isReceipt in [false, true] {
                let operation = Operation(action: action, isReceipt: isReceipt)
                let response = try operation.response()
                for (scenario, active, afterClient, beforeResponse) in [
                    ("stable session", original, SessionChange.unchanged, SessionChange.unchanged),
                    ("rotation before capture", rotated, .unchanged, .unchanged),
                    ("rotation during client creation", original, .replace(rotated), .unchanged),
                    ("rotation during request", original, .unchanged, .replace(rotated)),
                ] {
                    transport.withLock { $0 = Transport(
                        active: active, afterRequestClient: afterClient,
                        beforeResponse: beforeResponse, response: response
                    ) }
                    let result = try await operation.call(expected: identity)
                    try check(result, "\(operation) \(scenario): expected a confirmed result")
                    try operation.checkDispatch(bearer: active.accessToken, scenario: scenario)
                }

                for (scenario, active, afterClient) in [
                    ("re-login before capture", replacement, SessionChange.unchanged),
                    ("missing session claim", missingID, .unchanged),
                    ("re-login during client creation", original, .replace(replacement)),
                ] {
                    transport.withLock { $0 = Transport(active: active, afterRequestClient: afterClient, response: response) }
                    try await expectError(.ownerChanged, operation: operation, identity: identity, scenario: scenario)
                    try check(transport.withLock { $0.invocations.isEmpty }, "\(operation) \(scenario): dispatched")
                }

                for (scenario, replacementSession) in [("re-login", replacement), ("sign-out", nil)] {
                    for replyError in [nil, serverError] {
                        let phase = replyError == nil ? "success" : "error"
                        let lateResult = "\(scenario) before RPC \(phase)"
                        transport.withLock { $0 = Transport(
                            beforeResponse: .replace(replacementSession), response: response, error: replyError
                        ) }
                        try await expectError(.ownerChanged, operation: operation, identity: identity, scenario: lateResult)
                        try operation.checkDispatch(bearer: original.accessToken, scenario: lateResult)
                    }
                }

                transport.withLock { $0 = Transport(error: serverError) }
                do {
                    _ = try await operation.call(expected: identity)
                    throw FixtureError.assertionFailed("\(operation) stable session: swallowed the RPC error")
                } catch let error as PostgrestError {
                    try check(error == serverError, "\(operation) stable session: changed the RPC error")
                }
                try operation.checkDispatch(bearer: original.accessToken, scenario: "server error within original session")

                if isReceipt {
                    transport.withLock { $0 = Transport(error: missingReceiptRPC) }
                    let fallback = try await operation.call(expected: identity)
                    try check(!fallback, "\(operation): missing receipt function confirmed the request")
                    try operation.checkDispatch(bearer: original.accessToken, scenario: "missing receipt function")
                    transport.withLock { $0 = Transport(
                        beforeResponse: .replace(replacement), error: missingReceiptRPC
                    ) }
                    try await expectError(.ownerChanged, operation: operation, identity: identity, scenario: "re-login before receipt fallback")
                    try operation.checkDispatch(bearer: original.accessToken, scenario: "re-login before receipt fallback")
                } else {
                    let wrongDeliverable = try operation.response(deliverable: dealID)
                    transport.withLock { $0 = Transport(response: wrongDeliverable) }
                    try await expectError(.mismatchedResult, operation: operation, identity: identity, scenario: "wrong deliverable response")
                    try operation.checkDispatch(bearer: original.accessToken, scenario: "wrong deliverable response")
                }
            }
        }
    }
}
