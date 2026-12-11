import Foundation

struct EmailRecoverySessionPolicy {
    struct Identity: Hashable {
        let ownerID: UUID
        let sessionID: UUID?
    }
}

struct Factor: Equatable {
    enum Status: Equatable { case verified, unverified }
    let id: String
    let factorType: String
    let status: Status
    let friendlyName: String?
}

struct User {
    let id: UUID
    let factors: [Factor]?
}

struct Session {
    let user: User
    let accessToken: String
    let refreshToken: String
    let expiresAt: Double
    let isExpired: Bool
}

struct MFAChallengeParams { let factorId: String }
struct MFAVerifyParams {
    let factorId: String
    let challengeId: String
    let code: String
}
struct MFAChallenge {
    let type: String
    let id: String
    let expiresAt: Double
}

struct AuthError: Error {
    enum Code { case mfaVerificationFailed, mfaChallengeExpired, overRequestRateLimit, other }
    let errorCode: Code
}

private enum FixtureError: Error { case missingSession, rejectedCode }

private final class FixtureState {
    static let shared = FixtureState()
    var mainSession: Session?
    var factors: [Factor] = []
    var calls: [String] = []
    var seedAccessToken: String?
    var seedRefreshToken: String?
    var refreshedAccessToken: String?
    var challengeFactorID: String?
    var verifyFactorID: String?
    var verifyChallengeID: String?
    var verifyCode: String?
    var challengeResponse = MFAChallenge(type: "totp", id: UUID().uuidString, expiresAt: Date().timeIntervalSince1970 + 90)
    var verifyError = false
    var afterSeed: (() -> Void)?
    var afterChallenge: (() -> Void)?
    var afterVerify: (() -> Void)?
    var installCount = 0
    var installedSession: Session?
    var seedContinuation: CheckedContinuation<Void, Never>?
    var seedStarted = false
    var pauseSeed = false
    var requestSessionConfiguration: URLSessionConfiguration?
}

enum EmailAuthService {
    static var activeRecoveryIdentity: EmailRecoverySessionPolicy.Identity? {
        FixtureState.shared.mainSession.map(recoveryIdentity)
    }

    static func recoveryIdentity(_ session: Session) -> EmailRecoverySessionPolicy.Identity {
        let parts = session.accessToken.split(separator: ".", omittingEmptySubsequences: false)
        var sessionID: UUID?
        if parts.count == 3,
           let payload = Data(base64Encoded: String(parts[1])),
           let claims = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
           let value = claims["session_id"] as? String {
            sessionID = UUID(uuidString: value)
        }
        return EmailRecoverySessionPolicy.Identity(ownerID: session.user.id, sessionID: sessionID)
    }
}

final class MFAClient {
    func challenge(params: MFAChallengeParams) async throws -> MFAChallenge {
        let state = FixtureState.shared
        state.calls.append("challenge")
        state.challengeFactorID = params.factorId
        state.afterChallenge?()
        return state.challengeResponse
    }

    func verify(params: MFAVerifyParams) async throws -> Session {
        let state = FixtureState.shared
        state.calls.append("verify")
        state.verifyFactorID = params.factorId
        state.verifyChallengeID = params.challengeId
        state.verifyCode = params.code
        state.afterVerify?()
        if state.verifyError { throw FixtureError.rejectedCode }
        guard let base = state.mainSession else { throw FixtureError.missingSession }
        let verified = Session(
            user: base.user,
            accessToken: base64Token(owner: base.user.id, sessionID: sessionClaimID(base.accessToken), aal: "aal2"),
            refreshToken: "verified-refresh-token",
            expiresAt: Date().timeIntervalSince1970 + 3600,
            isExpired: false
        )
        return verified
    }
}

final class AuthClient {
    let isolated: Bool
    let mfa = MFAClient()
    var currentSession: Session? { FixtureState.shared.mainSession }

    init(isolated: Bool) { self.isolated = isolated }

    var session: Session {
        get async throws {
            FixtureState.shared.calls.append(isolated ? "isolated-session" : "main-session")
            guard let session = FixtureState.shared.mainSession else { throw FixtureError.missingSession }
            return session
        }
    }

    func user(jwt: String) async throws -> User {
        FixtureState.shared.calls.append("user")
        guard let session = FixtureState.shared.mainSession, jwt == session.accessToken else {
            throw FixtureError.missingSession
        }
        return User(id: session.user.id, factors: FixtureState.shared.factors)
    }

    func setSession(accessToken: String, refreshToken: String) async throws -> Session {
        let state = FixtureState.shared
        state.calls.append("seed")
        state.seedAccessToken = accessToken
        state.seedRefreshToken = refreshToken
        guard let current = state.mainSession, current.accessToken == accessToken else {
            throw FixtureError.missingSession
        }
        state.afterSeed?()
        if state.pauseSeed {
            state.seedStarted = true
            await withCheckedContinuation { state.seedContinuation = $0 }
        }
        return Session(
            user: User(id: current.user.id, factors: state.factors),
            accessToken: accessToken, refreshToken: refreshToken,
            expiresAt: current.expiresAt, isExpired: false
        )
    }

    func refreshSession() async throws -> Session {
        let state = FixtureState.shared
        state.calls.append("refresh")
        guard let current = state.mainSession else { throw FixtureError.missingSession }
        let refreshed = Session(
            user: current.user,
            accessToken: StaffSupportVerificationServiceTests.makeToken(
                owner: current.user.id, sid: StaffSupportVerificationServiceTests.sessionID, aal: "aal1"
            ),
            refreshToken: "rotated-refresh-token",
            expiresAt: Date().timeIntervalSince1970 + 3600,
            isExpired: false
        )
        state.refreshedAccessToken = refreshed.accessToken
        state.mainSession = refreshed
        return refreshed
    }
}

final class SupabaseClient {
    let auth: AuthClient
    init(isolated: Bool) { auth = AuthClient(isolated: isolated) }
}

enum CosignBackend {
    static var sharedClient = SupabaseClient(isolated: false)
    static var client: SupabaseClient { get throws { sharedClient } }

    static func ephemeralAuthClient(session: URLSession = .shared) throws -> SupabaseClient {
        FixtureState.shared.calls.append("ephemeral-client")
        FixtureState.shared.requestSessionConfiguration = session.configuration
        return SupabaseClient(isolated: true)
    }

    static func installStaffAssurance(
        _ verified: Session, expected: EmailRecoverySessionPolicy.Identity
    ) throws -> Bool {
        let state = FixtureState.shared
        state.calls.append("install")
        guard let current = state.mainSession,
              EmailAuthService.recoveryIdentity(current) == expected,
              StaffSupportVerificationPolicy.acceptsSession(
                expected: expected, current: current, verified: verified
              ) else { return false }
        state.installCount += 1
        state.installedSession = verified
        state.mainSession = verified
        return true
    }
}

private func sessionClaimID(_ token: String) -> UUID? {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3, let payload = Data(base64Encoded: String(parts[1])),
          let claims = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
          let value = claims["session_id"] as? String else { return nil }
    return UUID(uuidString: value)
}

private func base64Token(owner: UUID, sessionID: UUID?, aal: String) -> String {
    let claims: [String: Any] = ["sub": owner.uuidString, "session_id": sessionID?.uuidString ?? "", "aal": aal]
    let data = try! JSONSerialization.data(withJSONObject: claims, options: [.sortedKeys])
    let payload = data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    return "header.\(payload).signature"
}

<EXTRACTED_STAFF_POLICY>

<EXTRACTED_STAFF_ERROR>

<EXTRACTED_STAFF_SERVICE>

@main
struct StaffSupportVerificationServiceTests {
    static let owner = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
    static let sessionID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
    static let factorID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
    static let otherOwner = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
    static let otherSessionID = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
    static let code = "029481"

    static func main() async {
        validDigitsAndAssurancePolicy()
        await verifiedFactorsAreServerReadAndFiltered()
        await exactSessionAndFactorAreUsedWithoutRefreshSeed()
        await invalidCodeAndRejectedCodeDoNotInstall()
        await staleFactorAndInvalidChallengesStopFlow()
        await changedSessionBeforeChallengeStopsFlow()
        await changedSessionBeforeVerifyStopsFlow()
        await changedSessionBeforeInstallCannotWrite()
        await cancellationBeforeChallengeStopsFlow()
        await cancellationBeforeVerifyStopsFlow()
        await cancellationBeforeInstallStopsFlow()
        await elevatedSessionDoesNotRewrite()
        await dueRefreshPrecedesIsolatedAuth()
        await concurrentAttemptsAreSingleFlight()
        queueEntryRequiresAAL2SourceGate()
        backgroundPreservesVerifyButDismissalCancelsIt()
        print("Staff Support authenticator service acceptance passed.")
    }

    static func validDigitsAndAssurancePolicy() {
        expect(StaffSupportVerificationPolicy.isValidCode(code), "Six ASCII digits must be accepted")
        for invalid in ["12345", "1234567", "12 456", "12-456", "１２３４５６", "12345x", ""] {
            expect(!StaffSupportVerificationPolicy.isValidCode(invalid), "Invalid authenticator input was accepted")
        }
        let low = makeSession(owner: owner, sid: sessionID, aal: "aal1")
        let high = makeSession(owner: owner, sid: sessionID, aal: "aal2")
        let other = makeSession(owner: owner, sid: otherSessionID, aal: "aal2")
        expect(!StaffSupportVerificationPolicy.isElevated(low), "AAL1 must not unlock Staff queue")
        expect(StaffSupportVerificationPolicy.isElevated(high), "AAL2 should be recognized")
        expect(StaffSupportVerificationPolicy.acceptsSession(expected: identity, current: low, verified: high),
               "Verified AAL2 session must retain owner and exact Auth session")
        expect(!StaffSupportVerificationPolicy.acceptsSession(expected: identity, current: low, verified: other),
               "A verified token for a different session must be rejected")
    }

    static func verifiedFactorsAreServerReadAndFiltered() async {
        reset()
        FixtureState.shared.factors = [
            Factor(id: factorID.uuidString, factorType: "totp", status: .verified, friendlyName: "QA Authenticator"),
            Factor(id: UUID().uuidString, factorType: "totp", status: .unverified, friendlyName: nil),
            Factor(id: UUID().uuidString, factorType: "phone", status: .verified, friendlyName: nil),
            Factor(id: "malformed-id", factorType: "totp", status: .verified, friendlyName: nil),
        ]
        let found = try! await StaffSupportVerificationService.factors(for: identity)
        expect(found.map(\.id) == [factorID.uuidString], "Only verified TOTP factors with current UUID IDs are offered")
        expect(FixtureState.shared.calls == ["main-session", "user"], "Factor discovery must be an Auth read only")
        expect(FixtureState.shared.installCount == 0, "Factor discovery must never rewrite the session")
    }

    static func exactSessionAndFactorAreUsedWithoutRefreshSeed() async {
        reset()
        FixtureState.shared.factors = [verifiedFactor]
        try! await StaffSupportVerificationService.verify(code: code, factorID: factorID.uuidString, identity: identity)
        let state = FixtureState.shared
        expect(state.seedAccessToken == originalSession.accessToken, "The exact captured access token must seed isolated Auth")
        expect(state.seedRefreshToken == "", "No true refresh token may reach the isolated client")
        expect(state.challengeFactorID == factorID.uuidString, "Challenge must bind the selected verified factor")
        expect(state.verifyFactorID == factorID.uuidString, "Verify must use the selected factor")
        expect(state.verifyChallengeID == state.challengeResponse.id, "Verify must use the challenge returned by Auth")
        expect(state.verifyCode == code, "The submitted code must reach only the MFA verify endpoint")
        expect(state.installCount == 1 && state.installedSession.map(StaffSupportVerificationPolicy.isElevated) == true,
               "Only verified same-session AAL2 may be installed")
    }

    static func invalidCodeAndRejectedCodeDoNotInstall() async {
        reset()
        do {
            try await StaffSupportVerificationService.verify(code: "۱۲۳۴۵۶", factorID: factorID.uuidString, identity: identity)
            fail("Non-ASCII input should be rejected")
        } catch { }
        expect(FixtureState.shared.calls.isEmpty, "Invalid input must not create a client or contact MFA")

        reset()
        FixtureState.shared.factors = [verifiedFactor]
        FixtureState.shared.verifyError = true
        do {
            try await StaffSupportVerificationService.verify(code: code, factorID: factorID.uuidString, identity: identity)
            fail("Rejected code should propagate")
        } catch { }
        expect(FixtureState.shared.calls.contains("verify"), "Rejected code must come from verify")
        expect(FixtureState.shared.installCount == 0, "Rejected MFA must never install a session")
    }

    static func staleFactorAndInvalidChallengesStopFlow() async {
        reset(); FixtureState.shared.factors = [verifiedFactor]
        await expectFailure {
            try await StaffSupportVerificationService.verify(
                code: code, factorID: UUID().uuidString, identity: identity
            )
        }
        expect(!FixtureState.shared.calls.contains("challenge"),
               "A factor omitted from the current server-verified list must not be challenged")
        expect(FixtureState.shared.installCount == 0, "A stale factor must not install assurance")

        for challenge in [
            MFAChallenge(type: "phone", id: UUID().uuidString, expiresAt: Date().timeIntervalSince1970 + 90),
            MFAChallenge(type: "totp", id: "not-a-uuid", expiresAt: Date().timeIntervalSince1970 + 90),
            MFAChallenge(type: "totp", id: UUID().uuidString, expiresAt: Date().timeIntervalSince1970 - 1),
        ] {
            reset(); FixtureState.shared.factors = [verifiedFactor]
            FixtureState.shared.challengeResponse = challenge
            await expectFailure {
                try await StaffSupportVerificationService.verify(
                    code: code, factorID: factorID.uuidString, identity: identity
                )
            }
            expect(FixtureState.shared.calls.contains("challenge") && !FixtureState.shared.calls.contains("verify"),
                   "Only a current UUID TOTP challenge may proceed to code verification")
            expect(FixtureState.shared.installCount == 0, "An invalid challenge must not install assurance")
        }
    }

    static func changedSessionBeforeChallengeStopsFlow() async {
        reset(); FixtureState.shared.factors = [verifiedFactor]
        FixtureState.shared.afterSeed = { FixtureState.shared.mainSession = makeSession(owner: otherOwner, sid: otherSessionID, aal: "aal1") }
        await expectFailure { try await StaffSupportVerificationService.verify(code: code, factorID: factorID.uuidString, identity: identity) }
        expect(!FixtureState.shared.calls.contains("challenge") && FixtureState.shared.installCount == 0,
               "An account/session switch after seeding must stop before challenge")
    }

    static func changedSessionBeforeVerifyStopsFlow() async {
        reset(); FixtureState.shared.factors = [verifiedFactor]
        FixtureState.shared.afterChallenge = { FixtureState.shared.mainSession = makeSession(owner: otherOwner, sid: otherSessionID, aal: "aal1") }
        await expectFailure { try await StaffSupportVerificationService.verify(code: code, factorID: factorID.uuidString, identity: identity) }
        expect(FixtureState.shared.calls.contains("challenge") && !FixtureState.shared.calls.contains("verify"),
               "A session switch after challenge must stop before verify")
        expect(FixtureState.shared.installCount == 0, "A switched session must not be installed")
    }

    static func changedSessionBeforeInstallCannotWrite() async {
        reset(); FixtureState.shared.factors = [verifiedFactor]
        FixtureState.shared.afterVerify = { FixtureState.shared.mainSession = makeSession(owner: otherOwner, sid: otherSessionID, aal: "aal1") }
        await expectFailure { try await StaffSupportVerificationService.verify(code: code, factorID: factorID.uuidString, identity: identity) }
        expect(FixtureState.shared.calls.contains("install"), "The exact verified response must be checked at the storage boundary")
        expect(FixtureState.shared.installCount == 0, "A stale owner/session may not overwrite current Auth storage")
    }

    static func cancellationBeforeChallengeStopsFlow() async {
        reset(); FixtureState.shared.factors = [verifiedFactor]
        var operation: Task<Void, any Error>!
        operation = Task { try await StaffSupportVerificationService.verify(code: code, factorID: factorID.uuidString, identity: identity) }
        FixtureState.shared.afterSeed = { operation.cancel() }
        await expectTaskFailure(operation)
        expect(!FixtureState.shared.calls.contains("challenge") && FixtureState.shared.installCount == 0,
               "Cancellation after seed must stop before challenge")
    }

    static func cancellationBeforeVerifyStopsFlow() async {
        reset(); FixtureState.shared.factors = [verifiedFactor]
        var operation: Task<Void, any Error>!
        operation = Task { try await StaffSupportVerificationService.verify(code: code, factorID: factorID.uuidString, identity: identity) }
        FixtureState.shared.afterChallenge = { operation.cancel() }
        await expectTaskFailure(operation)
        expect(FixtureState.shared.calls.contains("challenge") && !FixtureState.shared.calls.contains("verify"),
               "Cancellation after challenge must stop before verify")
    }

    static func cancellationBeforeInstallStopsFlow() async {
        reset(); FixtureState.shared.factors = [verifiedFactor]
        var operation: Task<Void, any Error>!
        operation = Task { try await StaffSupportVerificationService.verify(code: code, factorID: factorID.uuidString, identity: identity) }
        FixtureState.shared.afterVerify = { operation.cancel() }
        await expectTaskFailure(operation)
        expect(FixtureState.shared.calls.contains("verify") && !FixtureState.shared.calls.contains("install"),
               "Cancellation after verification response must stop before keychain install")
        expect(FixtureState.shared.installCount == 0, "Cancellation must not rewrite Auth storage")
    }

    static func elevatedSessionDoesNotRewrite() async {
        reset(aal: "aal2")
        try! await StaffSupportVerificationService.verify(code: code, factorID: factorID.uuidString, identity: identity)
        expect(FixtureState.shared.calls == ["main-session"], "An already elevated session must not refresh or make isolated Auth requests")
        expect(FixtureState.shared.installCount == 0, "Repeated verification must not rewrite the same session")
    }

    static func dueRefreshPrecedesIsolatedAuth() async {
        reset(expiry: Date().timeIntervalSince1970 + 60)
        FixtureState.shared.factors = [verifiedFactor]
        try! await StaffSupportVerificationService.verify(code: code, factorID: factorID.uuidString, identity: identity)
        let state = FixtureState.shared
        guard let refresh = state.calls.firstIndex(of: "refresh"),
              let isolated = state.calls.firstIndex(of: "ephemeral-client") else {
            fail("A near-expiry session must refresh before isolated verification")
        }
        expect(refresh < isolated, "The due refresh must finish before creating the isolated client")
        expect(state.seedAccessToken == state.refreshedAccessToken,
               "The isolated client should receive the refreshed first-factor access token")
        expect(state.seedRefreshToken == "", "The real refresh token must not be passed to the isolated client")
        expect(state.installCount == 1, "Successful MFA should install the matching AAL2 session")
        let config = state.requestSessionConfiguration
        expect(config?.timeoutIntervalForRequest == 10 && config?.timeoutIntervalForResource == 10,
               "The isolated URLSession should have short request and resource timeouts")
        expect(config?.urlCache?.diskCapacity == 0 && config?.httpCookieStorage?.cookies?.isEmpty == true,
               "The ephemeral URLSession must use a nonpersistent cache and empty private cookie jar")
    }

    @MainActor
    static func concurrentAttemptsAreSingleFlight() async {
        reset(); FixtureState.shared.factors = [verifiedFactor]
        FixtureState.shared.pauseSeed = true
        let first = Task {
            try await StaffSupportVerificationService.verify(
                code: code, factorID: factorID.uuidString, identity: identity
            )
        }
        while !FixtureState.shared.seedStarted { await Task.yield() }
        let callsBeforeSecond = FixtureState.shared.calls
        await expectFailure {
            try await StaffSupportVerificationService.verify(
                code: "123456", factorID: factorID.uuidString, identity: identity
            )
        }
        expect(FixtureState.shared.calls == callsBeforeSecond,
               "A concurrent verify must be rejected before touching Auth")
        FixtureState.shared.seedContinuation?.resume()
        FixtureState.shared.seedContinuation = nil
        try! await first.value
        expect(FixtureState.shared.installCount == 1, "Only the original in-flight operation may install assurance")
    }

    static func queueEntryRequiresAAL2SourceGate() {
        let source = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
        let verifiedStart = source.range(of: "if case .verified(let identity) = sessionState {")!.upperBound
        let verifiedContent = source[verifiedStart...].components(separatedBy: ".id(identity)")[0]
        expect(verifiedContent.contains("StaffSupportQueueView(appearance: appearance)"),
               "The direct Support queue must render in the verified state")
        expect(verifiedContent.contains("StaffReleaseCaseworkView(appearance: appearance)"),
               "The Release casework menu must render in the verified state")
        expect(source.contains("else if StaffSupportVerificationPolicy.isElevated(session) { next = .verified(identity) }"),
               "The UI must mark a session verified only after checking AAL2")
        expect(source.contains("verifiedTOTP(for: pinned.user).contains(where: { $0.id == factorID })"),
               "The selected factor must still be server-confirmed after isolated session seeding")
    }

    static func backgroundPreservesVerifyButDismissalCancelsIt() {
        let source = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
        let background = ".onChange(of: scenePhase) { _, phase in\n            if phase == .background {\n                code = \"\"\n                codeFocused = false\n            }\n        }"
        expect(source.contains(background), "Backgrounding should clear code without cancelling the in-flight verify")
        expect(source.contains(".onDisappear { clearVerificationInput() }"),
               "Dismissing the verification screen must clear and cancel")
        let cleanupStart = source.range(of: "private func clearVerificationInput()")!.lowerBound
        expect(source[cleanupStart...].contains("verificationTask?.cancel()"),
               "Dismissal cleanup must cancel the in-flight task")
    }

    static var identity: EmailRecoverySessionPolicy.Identity { EmailAuthService.recoveryIdentity(originalSession) }
    static var verifiedFactor: Factor { Factor(id: factorID.uuidString, factorType: "totp", status: .verified, friendlyName: nil) }
    static var originalSession: Session { makeSession(owner: owner, sid: sessionID, aal: "aal1") }

    static func makeSession(
        owner: UUID, sid: UUID, aal: String,
        expiry: Double = Date().timeIntervalSince1970 + 3600
    ) -> Session {
        let access = makeToken(owner: owner, sid: sid, aal: aal)
        return Session(
            user: User(id: owner, factors: nil), accessToken: access,
            refreshToken: "real-refresh-token", expiresAt: expiry, isExpired: false
        )
    }

    static func makeToken(owner: UUID, sid: UUID, aal: String) -> String {
        let claims: [String: Any] = ["sub": owner.uuidString, "session_id": sid.uuidString, "aal": aal]
        let data = try! JSONSerialization.data(withJSONObject: claims, options: [.sortedKeys])
        let payload = data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "header.\(payload).signature"
    }

    static func reset(aal: String = "aal1", expiry: Double = Date().timeIntervalSince1970 + 3600) {
        let session = makeSession(owner: owner, sid: sessionID, aal: aal, expiry: expiry)
        FixtureState.shared.mainSession = session
        FixtureState.shared.factors = []
        FixtureState.shared.calls = []
        FixtureState.shared.seedAccessToken = nil
        FixtureState.shared.seedRefreshToken = nil
        FixtureState.shared.refreshedAccessToken = nil
        FixtureState.shared.challengeFactorID = nil
        FixtureState.shared.verifyFactorID = nil
        FixtureState.shared.verifyChallengeID = nil
        FixtureState.shared.verifyCode = nil
        FixtureState.shared.challengeResponse = MFAChallenge(type: "totp", id: UUID().uuidString, expiresAt: Date().timeIntervalSince1970 + 90)
        FixtureState.shared.verifyError = false
        FixtureState.shared.afterSeed = nil
        FixtureState.shared.afterChallenge = nil
        FixtureState.shared.afterVerify = nil
        FixtureState.shared.installCount = 0
        FixtureState.shared.installedSession = nil
        FixtureState.shared.seedContinuation = nil
        FixtureState.shared.seedStarted = false
        FixtureState.shared.pauseSeed = false
        FixtureState.shared.requestSessionConfiguration = nil
        CosignBackend.sharedClient = SupabaseClient(isolated: false)
    }

    static func expectFailure(_ operation: () async throws -> Void) async {
        do { try await operation(); fail("Expected operation to fail closed") } catch { }
    }

    static func expectTaskFailure(_ task: Task<Void, any Error>) async {
        do { try await task.value; fail("Expected canceled operation to fail") } catch { }
    }

    static func fail(_ message: String) -> Never {
        fputs("FAILED: \(message)\n", stderr)
        exit(1)
    }

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fail(message) }
    }
}
