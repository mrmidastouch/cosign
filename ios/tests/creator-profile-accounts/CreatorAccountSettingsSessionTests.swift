import Foundation
import Synchronization

// Insert production declarations.

struct Session: Sendable {
    struct User: Sendable { let id: UUID }
    let user: User
    let accessToken: String
}

private let owner = UUID(uuidString: "fc040000-0000-4000-8000-000000000001")!
private let originalID = UUID(uuidString: "fc040000-0000-4000-8000-000000000002")!
private let replacementID = UUID(uuidString: "fc040000-0000-4000-8000-000000000003")!
private let profile = UUID(uuidString: "fc040000-0000-4000-8000-000000000004")!

private func session(
    ownerID: UUID = owner, id: UUID? = originalID, tokenRevision: Int = 1
) -> Session {
    var claims: [String: Any] = ["revision": tokenRevision]
    if let id { claims["session_id"] = id.uuidString }
    let payload = try! JSONSerialization.data(withJSONObject: claims, options: .sortedKeys)
    let encoded = payload.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return Session(user: .init(id: ownerID), accessToken: "fixture.\(encoded).signature")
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
    let token: String?
    let arguments: Data
}

private struct Transport: Sendable {
    var active: Session? = session()
    var afterRequestClient: SessionChange = .unchanged
    var beforeResponse: SessionChange = .unchanged
    var invocations: [Invocation] = []
}

private let transport = Mutex(Transport())

private enum AuthFixtureError: Error {
    case unexpectedRPC
    case assertionFailed(String)
}

private enum EmailAuthService {
    static var activeRecoveryIdentity: EmailRecoverySessionPolicy.Identity? {
        transport.withLock { $0.active }.map(recoveryIdentity)
    }

    // Insert production recoveryIdentity.
}

struct SupabaseClient {
    struct Auth {
        var currentSession: Session? { transport.withLock { $0.active } }
    }

    struct Query {
        struct Response<Value> { let value: Value }
        let invocation: Invocation

        func execute<Value: Decodable>() async throws -> Response<Value> {
            transport.withLock { state in
                state.invocations.append(invocation)
            }
            await Task.yield()
            transport.withLock { state in
                state.beforeResponse.apply(to: &state.active)
            }
            let body: Data
            switch invocation.route {
            case "get_my_creator_account_settings":
                body = Data(#"{"profile_revision":15,"connections":[]}"#.utf8)
            case "set_my_creator_featured_accounts":
                body = Data("16".utf8)
            default:
                throw AuthFixtureError.unexpectedRPC
            }
            return Response(value: try JSONDecoder().decode(Value.self, from: body))
        }
    }

    let token: String?
    let auth = Auth()

    func rpc<Args: Encodable>(_ route: String, params: Args) -> Query {
        Query(invocation: .init(route: route, token: token, arguments: try! JSONEncoder().encode(params)))
    }
}

private enum CosignBackend {
    static var client: SupabaseClient { get throws { SupabaseClient(token: nil) } }

    static func client(accessToken: String, session _: URLSession) throws -> SupabaseClient {
        transport.withLock { state in
            state.afterRequestClient.apply(to: &state.active)
        }
        return SupabaseClient(token: accessToken)
    }
}

private enum Operation: String, CaseIterable {
    case load, save

    var route: String {
        self == .load ? "get_my_creator_account_settings" : "set_my_creator_featured_accounts"
    }

    var expectedRevision: Int64 { self == .load ? 15 : 16 }

    private static let firstConnection = UUID(uuidString: "fc040000-0000-4000-8000-000000000005")!
    private static let secondConnection = UUID(uuidString: "fc040000-0000-4000-8000-000000000006")!
    private static let attempt = PendingFeaturedAccountsSave(
        revision: 15,
        requestID: UUID(uuidString: "fc040000-0000-4000-8000-000000000007")!,
        connectionIDs: [secondConnection, firstConnection]
    )

    func call(expected: EmailRecoverySessionPolicy.Identity) async throws -> Int64? {
        switch self {
        case .load:
            let snapshot = try await CreatorAccountSettingsService.load(profileID: profile, expectedSession: expected)
            return snapshot.profile_revision
        case .save:
            return try await CreatorAccountSettingsService.save(
                profileID: profile, expectedSession: expected, attempt: Self.attempt
            )
        }
    }

    func checkSingleRequest(token: String, caseName: String) throws {
        let calls = transport.withLock { $0.invocations }
        try check(calls.count == 1, "\(caseName): expected one \(rawValue) dispatch")
        let call = calls[0]
        try check(call.route == route && call.token == token, "\(caseName): \(rawValue) used the wrong RPC or bearer")
        guard let payload = try JSONSerialization.jsonObject(with: call.arguments) as? [String: Any] else {
            throw AuthFixtureError.assertionFailed("\(caseName): RPC arguments must be an object")
        }
        try check(payload["p_profile_id"] as? String == profile.uuidString, "\(caseName): profile changed")
        if self == .save {
            try check(Set(payload.keys) == ["p_profile_id", "p_expected_revision", "p_request_id", "p_connection_ids"],
                      "\(caseName): save sent unexpected arguments")
            try check(payload["p_expected_revision"] as? Int == 15
                      && payload["p_request_id"] as? String == Self.attempt.requestID.uuidString,
                      "\(caseName): saved expected revision or request ID changed")
            try check(payload["p_connection_ids"] as? [String]
                        == [Self.firstConnection.uuidString, Self.secondConnection.uuidString],
                      "\(caseName): selected connections were not pinned in stable order")
        } else {
            try check(Set(payload.keys) == ["p_profile_id"], "\(caseName): read sent unexpected arguments")
        }
    }
}

private func check(_ condition: Bool, _ failure: String) throws {
    guard condition else { throw AuthFixtureError.assertionFailed(failure) }
}

private func state(_ configure: (inout Transport) -> Void) {
    transport.withLock { state in
        state = Transport()
        configure(&state)
    }
}

private func verifyRejected(
    _ operation: Operation, expected: EmailRecoverySessionPolicy.Identity, caseName: String
) async throws {
    do {
        _ = try await operation.call(expected: expected)
        throw AuthFixtureError.assertionFailed("\(caseName): \(operation.rawValue) published a stale result")
    } catch CreatorAccountSettingsServiceError.ownerChanged {
        return
    }
}

@main
private enum FeaturedAccountsSessionTests {
    static func main() async {
        do {
            try await run()
        } catch {
            print("Creator Social accounts session regression: \(error)")
            exit(EXIT_FAILURE)
        }
    }

    private static func run() async throws {
        let initiating = session()
        let expected = EmailAuthService.recoveryIdentity(initiating)
        let rotated = session(tokenRevision: 2)
        let replacement = session(id: replacementID)
        let ownerMismatch = session(ownerID: UUID())
        let unknownSession = session(id: nil)

        for operation in Operation.allCases {
            for (name, current) in [
                ("same-owner replacement at entry", replacement),
                ("different owner at entry", ownerMismatch),
                ("missing session ID", unknownSession),
            ] {
                state { $0.active = current }
                try await verifyRejected(operation, expected: expected, caseName: name)
                try check(transport.withLock { $0.invocations.isEmpty }, "\(name): \(operation.rawValue) made a request")
            }

            state { $0.active = nil }
            try await verifyRejected(operation, expected: expected, caseName: "signed-out entry")
            try check(transport.withLock { $0.invocations.isEmpty }, "signed-out \(operation.rawValue) made a request")

            state { $0.active = unknownSession }
            try await verifyRejected(
                operation, expected: EmailAuthService.recoveryIdentity(unknownSession), caseName: "both IDs missing"
            )
            try check(transport.withLock { $0.invocations.isEmpty }, "both missing session IDs made a request")

            state { $0.active = rotated }
            try check(try await operation.call(expected: expected) == operation.expectedRevision,
                      "rotated same-session \(operation.rawValue) did not return its result")
            try operation.checkSingleRequest(token: rotated.accessToken, caseName: "rotation before dispatch")

            state { $0.beforeResponse = .replace(rotated) }
            try check(try await operation.call(expected: expected) == operation.expectedRevision,
                      "same-session rotation while pending lost the result")
            try operation.checkSingleRequest(token: initiating.accessToken, caseName: "rotation during request")

            state { $0.beforeResponse = .replace(replacement) }
            try await verifyRejected(operation, expected: expected, caseName: "same-owner replacement while pending")
            try operation.checkSingleRequest(token: initiating.accessToken, caseName: "replacement during request")

            state { $0.beforeResponse = .replace(nil) }
            try await verifyRejected(operation, expected: expected, caseName: "signed out while pending")
            try operation.checkSingleRequest(token: initiating.accessToken, caseName: "sign-out during request")

            state { $0.afterRequestClient = .replace(replacement) }
            try await verifyRejected(operation, expected: expected, caseName: "same-owner replacement at client creation")
            try check(transport.withLock { $0.invocations.isEmpty },
                      "replacement after client creation dispatched \(operation.rawValue)")

            print("Creator Social accounts \(operation.rawValue) passed exact authenticated session and bearer checks.")
        }
    }
}
