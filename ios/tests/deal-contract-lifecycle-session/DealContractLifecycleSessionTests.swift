import CryptoKit
import Foundation
import Synchronization

// Insert production declarations.

struct Session: Sendable {
    struct User: Sendable { let id: UUID }
    let user: User
    let accessToken: String
}

struct PostgrestError: Error {
    let code: String?
    let message: String
}

private let owner = UUID(uuidString: "dc120000-0000-4000-8000-000000000001")!
private let originalID = UUID(uuidString: "dc120000-0000-4000-8000-000000000002")!
private let replacementID = UUID(uuidString: "dc120000-0000-4000-8000-000000000003")!
private let deal = UUID(uuidString: "dc120000-0000-4000-8000-000000000004")!
private let request = UUID(uuidString: "dc120000-0000-4000-8000-000000000005")!
private let brandRequest = UUID(uuidString: "dc120000-0000-4000-8000-000000000006")!
private let withdrawalWorkspace = UUID(uuidString: "dc120000-0000-4000-8000-000000000007")!
private let withdrawalRequest = UUID(uuidString: "dc120000-0000-4000-8000-000000000008")!
private let withdrawalToken = "signed_pre_start:signed:accepted_signed:accepted"
private let termsHash = String(repeating: "b", count: 64)
private let templateHash = String(repeating: "c", count: 64)
private let version = 7
private let policy = "qa-signing-policy-v3"
private let signature = "Creator Fixture"
private let brandSignature = "Brand Fixture"

private func session(id: UUID? = originalID, tokenRevision: Int = 1, ownerID: UUID = owner) -> Session {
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

    func apply(to current: inout Session?) {
        if case .replace(let session) = self { current = session }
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
    var responseOverride: Data?
    var responseError: PostgrestError?
    var invocations: [Invocation] = []
}

private let transport = Mutex(Transport())

private enum FixtureError: Error {
    case signedOut
    case unexpectedRPC(String)
    case assertionFailed(String)
}

private enum EmailAuthService {
    // Insert production recoveryIdentity.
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
                if let error = state.responseError { throw error }
                return state.responseOverride
            }
            guard let operation = Operation.allCases.first(where: { $0.route == invocation.route }) else {
                throw FixtureError.unexpectedRPC(invocation.route)
            }
            let data = try response ?? operation.response()
            return Response(value: try JSONDecoder().decode(Value.self, from: data))
        }
    }

    let token: String?
    let auth = Auth()

    func rpc<Parameters: Encodable>(_ route: String, params: Parameters) throws -> Query {
        Query(invocation: .init(route: route, token: token, arguments: try JSONEncoder().encode(params)))
    }
}

private enum CosignBackend {
    static var client: SupabaseClient { get throws { SupabaseClient(token: nil) } }

    static func client(accessToken: String) throws -> SupabaseClient {
        transport.withLock { state in state.afterRequestClient.apply(to: &state.active) }
        return SupabaseClient(token: accessToken)
    }
}

private enum Operation: CaseIterable {
    case countersign, receipt, status, brandSend, brandReceipt, withdrawalStatus, withdraw

    var route: String {
        switch self {
        case .countersign: "sign_current_deal_contract"
        case .receipt, .brandReceipt: "get_my_deal_contract_lifecycle_receipt"
        case .status: "get_deal_contract_lifecycle_status"
        case .brandSend: "send_and_sign_deal_contract_for_creator_review"
        case .withdrawalStatus: "get_brand_pre_start_withdrawal"
        case .withdraw: "withdraw_brand_pre_start_agreement"
        }
    }

    private static let attempt = DealContractLifecycleAttempt(
        actorUserID: owner, dealID: deal, contractVersion: version, policyVersion: policy,
        requestID: request, action: .sign, termsSHA256: termsHash, templateSHA256: templateHash,
        signatureKind: .typedName, signatureValue: signature, consentAccepted: true
    )

    private static let brandAttempt = DealContractBrandSendAttempt(
        actorUserID: owner, dealID: deal, contractVersion: version, policyVersion: policy,
        termsSHA256: termsHash, signatureKind: .typedName, signatureValue: brandSignature,
        consentAccepted: true, requestID: brandRequest
    )

    private static let withdrawalAttempt = BrandPreStartWithdrawalAttempt(
        actorID: owner, workspaceID: withdrawalWorkspace, dealID: deal, version: version,
        stateToken: withdrawalToken, requestID: withdrawalRequest
    )

    func call(expected: EmailRecoverySessionPolicy.Identity) async throws -> Bool {
        switch self {
        case .countersign:
            let result = try await DealContractLifecycleService.perform(Self.attempt, expectedSession: expected)
            return result.deal_id == deal && result.contract_version == version
                && result.policy_version == policy && result.terms_sha256 == termsHash
                && result.contract_state == .signed && result.deal_stage == .signedPreStart
        case .receipt:
            return try await DealContractLifecycleService.hasReceipt(for: Self.attempt, expectedSession: expected)
        case .status:
            let result = try await DealContractLifecycleService.status(
                dealID: deal, expectedActorUserID: owner, expectedSession: expected
            )
            return result.deal_id == deal && result.contract_version == version
                && result.contract_state == .signed && result.deal_stage == .signedPreStart
        case .brandSend:
            let attempt = Self.brandAttempt
            let result = try await DealContractLifecycleService.send(
                actorUserID: attempt.actorUserID, dealID: attempt.dealID,
                expectedVersion: attempt.contractVersion, policyVersion: attempt.policyVersion,
                termsSHA256: attempt.termsSHA256, signatureKind: attempt.signatureKind,
                signatureValue: " \(attempt.signatureValue)\n", consentAccepted: attempt.consentAccepted,
                requestID: attempt.requestID, expectedSession: expected
            )
            return result.deal_id == deal && result.contract_version == version
                && result.policy_version == policy && result.contract_state == .sent
                && result.deal_stage == .contractPending
        case .brandReceipt:
            return try await DealContractLifecycleService.hasReceipt(for: Self.brandAttempt, expectedSession: expected)
        case .withdrawalStatus:
            let snapshot = try await Self.readWithdrawalStatus(expected: expected)
            return snapshot.map { Self.withdrawalAttempt.matches($0) && $0.isAgreement } ?? false
        case .withdraw:
            try await DealContractLifecycleService.withdrawBeforeStart(Self.withdrawalAttempt, expectedSession: expected)
            return true
        }
    }

    static func readWithdrawalStatus(expected: EmailRecoverySessionPolicy.Identity) async throws -> BrandPreStartWithdrawalState? {
        try await DealContractLifecycleService.preStartWithdrawalStatus(
            workspaceID: withdrawalWorkspace, dealID: deal, expectedActorUserID: owner, expectedSession: expected
        )
    }

    static func withdrawalRow(
        dealID: UUID = deal, contractVersion: Int = version, stateToken: String? = withdrawalToken, withdrawn: Bool = false
    ) -> [String: Any] {
        var row: [String: Any] = [
            "deal_id": dealID.uuidString, "contract_version": contractVersion,
            "contract_state": "signed", "withdrawn": withdrawn,
        ]
        row["state_token"] = stateToken
        return row
    }

    func response(terms: String = termsHash) throws -> Data {
        switch self {
        case .countersign:
            return try JSONSerialization.data(withJSONObject: [[
                "deal_id": deal.uuidString,
                "contract_version": version,
                "contract_state": "signed",
                "deal_stage": "signed_pre_start",
                "policy_version": policy,
                "terms_sha256": terms,
                "signed_at": "2026-12-11T15:23:17Z",
            ]])
        case .receipt, .brandReceipt:
            return Data("true".utf8)
        case .status:
            return try JSONSerialization.data(withJSONObject: [[
                "deal_id": deal.uuidString,
                "contract_version": version,
                "contract_state": "signed",
                "deal_stage": "signed_pre_start",
                "lifecycle_enabled": true,
                "can_send": false,
                "can_review": false,
                "can_sign": false,
                "can_start": false,
                "terms_sha256": terms,
            ]])
        case .brandSend:
            return try JSONSerialization.data(withJSONObject: [[
                "deal_id": deal.uuidString,
                "contract_version": version,
                "contract_state": "sent",
                "deal_stage": "contract_pending",
                "policy_version": policy,
                "terms_sha256": terms,
            ]])
        case .withdrawalStatus:
            return try JSONSerialization.data(withJSONObject: [Self.withdrawalRow()])
        case .withdraw:
            return Data(#""withdrawn_pre_start""#.utf8)
        }
    }

    func checkDispatch(token: String, scenario: String, count: Int = 1) throws {
        let calls = transport.withLock { $0.invocations }
        try check(calls.count == count, "\(self) \(scenario): dispatch count mismatch")

        var expected: [String: Any] = ["p_deal_id": deal.uuidString]
        switch self {
        case .status:
            break
        case .withdrawalStatus:
            expected["p_workspace_id"] = withdrawalWorkspace.uuidString
        case .withdraw:
            expected["p_workspace_id"] = withdrawalWorkspace.uuidString
            expected["p_expected_contract_version"] = version
            expected["p_expected_state"] = withdrawalToken
            expected["p_request_id"] = withdrawalRequest.uuidString
        case .countersign, .receipt, .brandSend, .brandReceipt:
            let isBrandOperation = self == .brandSend || self == .brandReceipt
            expected["p_expected_contract_version"] = version
            expected["p_expected_policy_version"] = policy
            expected["p_expected_terms_sha256"] = termsHash
            if !isBrandOperation { expected["p_expected_template_sha256"] = templateHash }
            expected["p_request_id"] = (isBrandOperation ? brandRequest : request).uuidString
            expected["p_signature_kind"] = "typed_name"
            expected["p_signature_value"] = isBrandOperation ? brandSignature : signature
            expected["p_consent_accepted"] = true
            if self == .receipt { expected["p_operation"] = "sign" }
            if self == .brandReceipt { expected["p_operation"] = "send" }
        }
        for call in calls {
            try check(call.route == route && call.token == token, "\(self) \(scenario): RPC or bearer mismatch")
            let actual = try JSONSerialization.jsonObject(with: call.arguments) as? NSDictionary
            try check(actual == expected as NSDictionary, "\(self) \(scenario): exact RPC payload mismatch")
        }
    }
}

private func check(_ condition: Bool, _ message: String) throws {
    guard condition else { throw FixtureError.assertionFailed(message) }
}

private func expectError(
    _ expected: DealContractLifecycleError,
    operation: Operation, identity: EmailRecoverySessionPolicy.Identity, scenario: String
) async throws {
    do {
        _ = try await operation.call(expected: identity)
        throw FixtureError.assertionFailed("\(operation) \(scenario): returned a result")
    } catch let error as DealContractLifecycleError {
        try check(error == expected, "\(operation) \(scenario): expected \(expected), got \(error)")
    }
}

@main
private enum DealContractLifecycleSessionTests {
    static func main() async {
        do {
            try await run()
            print("Creator countersign, Brand send and withdrawal, and agreement status and receipt session tests passed.")
        } catch {
            print("Agreement session tests failed: \(error)")
            exit(EXIT_FAILURE)
        }
    }

    static func run() async throws {
        let original = session()
        let rotated = session(tokenRevision: 2)
        let replacement = session(id: replacementID)
        let missingID = session(id: nil)
        let identity = EmailAuthService.recoveryIdentity(original)
        try check(identity.sessionID == originalID, "fixture must produce a valid session claim")
        try check(original.accessToken != rotated.accessToken, "token rotation must use a different bearer")
        try check(identity == EmailAuthService.recoveryIdentity(rotated), "rotation must preserve the session identity")

        for operation in Operation.allCases {
            transport.withLock { $0 = Transport() }
            let result = try await operation.call(expected: identity)
            try check(result, "\(operation) stable session: missing result")
            try operation.checkDispatch(token: original.accessToken, scenario: "stable session")

            for (scenario, active) in [("replacement before capture", replacement), ("missing session claim", missingID)] {
                transport.withLock { $0 = Transport(active: active) }
                try await expectError(.actorChanged, operation: operation, identity: identity, scenario: scenario)
                try check(transport.withLock { $0.invocations.isEmpty }, "\(operation) \(scenario): dispatched")
            }

            transport.withLock { $0 = Transport(afterRequestClient: .replace(replacement)) }
            try await expectError(.actorChanged, operation: operation, identity: identity, scenario: "replacement after capture")
            try check(transport.withLock { $0.invocations.isEmpty }, "\(operation) replacement after capture: dispatched")

            transport.withLock { $0 = Transport(active: rotated) }
            let rotatedBefore = try await operation.call(expected: identity)
            try check(rotatedBefore, "\(operation) token rotation before dispatch: missing result")
            try operation.checkDispatch(token: rotated.accessToken, scenario: "token rotation before dispatch")

            transport.withLock { $0 = Transport(beforeResponse: .replace(rotated)) }
            let rotatedAfter = try await operation.call(expected: identity)
            try check(rotatedAfter, "\(operation) token rotation during request: missing result")
            try operation.checkDispatch(token: original.accessToken, scenario: "token rotation during request")

            for (scenario, active) in [("replacement before response", replacement), ("sign-out before response", nil)] {
                transport.withLock { $0 = Transport(beforeResponse: .replace(active)) }
                try await expectError(.actorChanged, operation: operation, identity: identity, scenario: scenario)
                try operation.checkDispatch(token: original.accessToken, scenario: scenario)
            }
        }

        let transportError = PostgrestError(code: "40001", message: "fixture stale agreement")
        for operation in [Operation.brandSend, .brandReceipt] {
            transport.withLock { $0 = Transport(responseError: transportError) }
            do {
                _ = try await operation.call(expected: identity)
                throw FixtureError.assertionFailed("\(operation) stable session: ignored the RPC error")
            } catch {
                try check(DealContractLifecycleError.mapped(error) == .stale,
                    "\(operation) stable session: lost the original RPC error")
            }
            try operation.checkDispatch(token: original.accessToken, scenario: "RPC error within the original session")

            for (scenario, active) in [("replacement before error", replacement), ("sign-out before error", nil)] {
                transport.withLock { $0 = Transport(beforeResponse: .replace(active), responseError: transportError) }
                try await expectError(.actorChanged, operation: operation, identity: identity, scenario: scenario)
                try operation.checkDispatch(token: original.accessToken, scenario: scenario)
            }
        }

        let wrongTermsResponse = try Operation.countersign.response(terms: templateHash)
        transport.withLock { $0 = Transport(responseOverride: wrongTermsResponse) }
        try await expectError(.mismatchedResult, operation: .countersign, identity: identity, scenario: "wrong signed terms hash")
        try Operation.countersign.checkDispatch(token: original.accessToken, scenario: "wrong signed terms hash")

        for operation in [Operation.receipt, .brandReceipt] {
            transport.withLock { $0 = Transport(responseOverride: Data("false".utf8)) }
            let confirmed = try await operation.call(expected: identity)
            try check(!confirmed, "\(operation) absent receipt: confirmed the saved attempt")
            try operation.checkDispatch(token: original.accessToken, scenario: "absent receipt")
        }

        try await withdrawalStatusAndReplay(original: original, replacement: replacement, expected: identity)
        try await withdrawalFailures(original: original, replacement: replacement, expected: identity)
    }

    private static func withdrawalStatusAndReplay(
        original: Session, replacement: Session, expected: EmailRecoverySessionPolicy.Identity
    ) async throws {
        let read = Operation.withdrawalStatus
        let mutation = Operation.withdraw
        transport.withLock { $0 = Transport(responseOverride: Data("[]".utf8)) }
        let absent = try await Operation.readWithdrawalStatus(expected: expected)
        try check(absent == nil, "An inaccessible or unavailable withdrawal must have no status")
        try read.checkDispatch(token: original.accessToken, scenario: "status absent")

        let archived = try JSONSerialization.data(withJSONObject: [Operation.withdrawalRow(stateToken: nil, withdrawn: true)])
        transport.withLock { $0 = Transport(responseOverride: archived) }
        let archive = try await Operation.readWithdrawalStatus(expected: expected)
        try check(archive?.withdrawn == true && archive?.contract_state == .signed && archive?.state_token == nil,
                  "The archived response must keep the original signed agreement state and carry no action token")
        try read.checkDispatch(token: original.accessToken, scenario: "archived status")

        let newer = try JSONSerialization.data(withJSONObject: [Operation.withdrawalRow(contractVersion: version + 1)])
        transport.withLock { $0 = Transport(responseOverride: newer) }
        let allowsEarlierAttempt = try await read.call(expected: expected)
        try check(!allowsEarlierAttempt, "The saved attempt cannot match a freshly read status for a later version")
        try read.checkDispatch(token: original.accessToken, scenario: "later contract version")

        transport.withLock { $0 = Transport() }
        for _ in 0..<2 {
            _ = try await mutation.call(expected: expected)
        }
        try mutation.checkDispatch(token: original.accessToken, scenario: "exact saved-attempt replay", count: 2)

        // The new session reads current server status before explicitly resuming the original saved attempt.
        let newIdentity = EmailAuthService.recoveryIdentity(replacement)
        transport.withLock { $0 = Transport(active: replacement) }
        let confirmed = try await read.call(expected: newIdentity)
        try check(confirmed, "Recovery under a new session must be able to verify the same exact status")
        try read.checkDispatch(token: replacement.accessToken, scenario: "status rechecked in replacement session")

        transport.withLock { $0 = Transport(active: replacement) }
        _ = try await mutation.call(expected: newIdentity)
        try mutation.checkDispatch(token: replacement.accessToken, scenario: "explicit same-request retry in replacement session")
    }

    private static func withdrawalFailures(
        original: Session, replacement: Session, expected: EmailRecoverySessionPolicy.Identity
    ) async throws {
        for operation in [Operation.withdrawalStatus, .withdraw] {
            let revoked = PostgrestError(code: "42501", message: "fixture revoked Brand access")
            transport.withLock { $0 = Transport(responseError: revoked) }
            do {
                _ = try await operation.call(expected: expected)
                throw FixtureError.assertionFailed("\(operation): accepted a revoked Brand role")
            } catch let error as PostgrestError {
                try check(error.code == revoked.code, "\(operation) must preserve its trusted backend denial")
            }
            try operation.checkDispatch(token: original.accessToken, scenario: "revoked access in current session")

            for active in [replacement, nil] {
                transport.withLock { $0 = Transport(beforeResponse: .replace(active), responseError: revoked) }
                try await expectError(.actorChanged, operation: operation, identity: expected, scenario: "late revoked response")
                try operation.checkDispatch(token: original.accessToken, scenario: "late revoked response")
            }

            let differentOwner = session(ownerID: UUID())
            transport.withLock { $0 = Transport(active: differentOwner) }
            try await expectError(.actorChanged, operation: operation, identity: EmailAuthService.recoveryIdentity(differentOwner),
                                  scenario: "session owned by someone other than the named actor")
            try check(transport.withLock { $0.invocations.isEmpty }, "\(operation) dispatched under a different owner")

            let missingClaim = session(id: nil)
            transport.withLock { $0 = Transport(active: missingClaim) }
            try await expectError(.actorChanged, operation: operation, identity: EmailAuthService.recoveryIdentity(missingClaim),
                                  scenario: "both expected and active session claims are missing")
            try check(transport.withLock { $0.invocations.isEmpty }, "\(operation) accepted two absent session identifiers")
        }

        let missingRPC = PostgrestError(code: "PGRST202", message: "fixture older backend")
        transport.withLock { $0 = Transport(responseError: missingRPC) }
        do {
            _ = try await Operation.readWithdrawalStatus(expected: expected)
            throw FixtureError.assertionFailed("A missing status RPC must remain distinguishable from a nil result")
        } catch let error as PostgrestError {
            try check(error.code == missingRPC.code, "The older-backend withdrawal status should preserve its RPC code")
        }

        let row = Operation.withdrawalRow()
        for malformed in [[Operation.withdrawalRow(dealID: UUID())],
                          [Operation.withdrawalRow(contractVersion: 0)],
                          [Operation.withdrawalRow(stateToken: "contract_pending:sent:accepted:accepted")],
                          [Operation.withdrawalRow(withdrawn: true)], [row, row]] {
            let response = try JSONSerialization.data(withJSONObject: malformed)
            transport.withLock { $0 = Transport(responseOverride: response) }
            try await expectError(.mismatchedResult, operation: .withdrawalStatus, identity: expected, scenario: "malformed status")
            try Operation.withdrawalStatus.checkDispatch(token: original.accessToken, scenario: "malformed status")
        }

        transport.withLock { $0 = Transport(responseOverride: Data(#""signed""#.utf8)) }
        try await expectError(.mismatchedResult, operation: .withdraw, identity: expected, scenario: "RPC did not return an archive")
        try Operation.withdraw.checkDispatch(token: original.accessToken, scenario: "non-archive mutation result")
    }
}
