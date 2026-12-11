import Foundation

// Match the SDK storage contract while using the app's real storage wrapper
// with the in-memory implementation instead of touching Keychain.
protocol AuthLocalStorage: Sendable {
    func store(key: String, value: Data) throws
    func retrieve(key: String) throws -> Data?
    func remove(key: String) throws
}

struct UserIdentity: Codable, Sendable {
    let id: String
    let userId: UUID
    let provider: String
}

struct User: Codable, Sendable {
    let id: UUID
    let identities: [UserIdentity]?
}

struct Session: Codable, Sendable {
    var accessToken = "fixture-token"
    var user = User(id: UUID(), identities: nil)
}

struct AuthError: Error {
    enum Code { case overRequestRateLimit, overEmailSendRateLimit, other }
    let errorCode: Code
}

// Unused by the PKCE tests. Stub only the types needed to compile the full
// production AppAuthStorage, including its unrelated Staff method.
enum StaffSupportVerificationPolicy {
    static func acceptsSession(expected: EmailRecoverySessionPolicy.Identity, current: Session, verified: Session) -> Bool { false }
    static func isElevated(_ session: Session) -> Bool { false }
}

private actor SDKStorageActor {
    let storage: AppAuthStorage

    init(storage: AppAuthStorage) { self.storage = storage }

    func store(_ value: Data, key: String) throws { try storage.store(key: key, value: value) }
    func retrieve(_ key: String) throws -> Data? { try storage.retrieve(key: key) }
    func remove(_ key: String) throws { try storage.remove(key: key) }
}

private actor PKCEStorageRendezvous {
    private var waiting: CheckedContinuation<Void, Never>?

    func meet() async {
        if let waiting {
            self.waiting = nil
            waiting.resume()
        } else {
            await withCheckedContinuation { waiting = $0 }
        }
    }
}

struct SupabaseClient: Sendable {
    let auth: SDKEmailAuthFixture
}

actor SDKEmailAuthFixture {
    private(set) var exchangeCalls = 0
    private(set) var exchangedVerifiers: [Data] = []

    func storeVerifier(_ data: Data) throws {
        try PKCEBackendHarness.appAuthStorage.store(key: PKCEBackendHarness.verifierKey, value: data)
    }

    func session(from url: URL) throws -> Session {
        exchangeCalls += 1
        precondition(url.scheme == "pkce-test", "This SDK fixture must never dispatch a hosted request.")
        guard let verifier = try PKCEBackendHarness.appAuthStorage.retrieve(key: PKCEBackendHarness.verifierKey) else {
            preconditionFailure("Missing scoped verifiers must be rejected before SDK dispatch.")
        }
        exchangedVerifiers.append(verifier)
        try PKCEBackendHarness.appAuthStorage.remove(key: PKCEBackendHarness.verifierKey)
        return Session()
    }
}

final class EmailVerifierMemoryFixture: AuthLocalStorage, @unchecked Sendable {
    enum StorageError: Error { case readDenied }

    private let memory = EphemeralAuthStorage()
    private let lock = NSLock()
    private var readsFail = false

    func setReadFailure(_ enabled: Bool) {
        lock.withLock { readsFail = enabled }
    }

    func store(key: String, value: Data) throws { try memory.store(key: key, value: value) }

    func retrieve(key: String) throws -> Data? {
        guard !lock.withLock({ readsFail }) else { throw StorageError.readDenied }
        return try memory.retrieve(key: key)
    }

    func remove(key: String) throws { try memory.remove(key: key) }
}

enum PKCEBackendHarness {
    struct Configuration { let authStorageKey: String }

    static let sessionKey = "sb-native-email-callback-qa-auth-token"
    static let verifierKey = NativeEmailPKCEContext.sdkVerifierKey(for: sessionKey)
    static let configuration: Result<Configuration, Error> = .success(Configuration(authStorageKey: sessionKey))
    static let sdkMemory = EphemeralAuthStorage()
    static let verifierMemory = EmailVerifierMemoryFixture()
    static let appAuthStorage = AppAuthStorage(storage: sdkMemory, emailVerifierStorage: verifierMemory)
    static let client = SupabaseClient(auth: SDKEmailAuthFixture())
}

private actor PKCEOperationLatch {
    private var started = false
    private var observer: CheckedContinuation<Void, Never>?
    private var operation: CheckedContinuation<Void, Never>?

    func pause() async {
        started = true
        observer?.resume()
        observer = nil
        await withCheckedContinuation { operation = $0 }
    }

    func waitForOperation() async {
        if !started { await withCheckedContinuation { observer = $0 } }
    }

    func release() {
        operation?.resume()
        operation = nil
    }
}

@main
enum EmailRecoverySessionPolicyTests {
    static func main() async throws {
        let recoveryUser = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
        let otherUser = UUID(uuidString: "00000000-0000-0000-0000-000000000202")!
        let recoverySession = UUID(uuidString: "00000000-0000-0000-0000-000000000301")!
        let refreshedSession = UUID(uuidString: "00000000-0000-0000-0000-000000000302")!

        precondition(EmailRecoverySessionPolicy.matches(
            expectedUserID: recoveryUser, sessionUserID: recoveryUser
        ), "Password changes may complete for the captured recovery owner.")
        precondition(!EmailRecoverySessionPolicy.matches(
            expectedUserID: recoveryUser, sessionUserID: otherUser
        ), "A switched account must never receive the recovery password change.")

        let original = EmailRecoverySessionPolicy.Identity(
            ownerID: recoveryUser, sessionID: recoverySession
        )
        let refreshed = EmailRecoverySessionPolicy.Identity(
            ownerID: recoveryUser, sessionID: recoverySession
        )
        let newSession = EmailRecoverySessionPolicy.Identity(
            ownerID: recoveryUser, sessionID: refreshedSession
        )
        let otherOwnerSameSession = EmailRecoverySessionPolicy.Identity(
            ownerID: otherUser, sessionID: recoverySession
        )

        let committed = EmailRecoverySessionPolicy.Marker.recovering(original)
        let savedMarker = try! JSONEncoder().encode(committed)
        precondition(
            try! JSONDecoder().decode(EmailRecoverySessionPolicy.Marker.self, from: savedMarker) == committed,
            "The exact recovery marker survives process recreation."
        )
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(committed, active: refreshed) == committed,
            "A refreshed SDK session with the same owner and session ID restores the committed recovery fence."
        )
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(committed, active: newSession) == nil,
            "A different session for the same owner is a legitimate new identity after committed recovery."
        )
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(committed, active: otherOwnerSameSession) == nil,
            "A matching session ID cannot preserve the fence across an owner change."
        )

        let exchanging = EmailRecoverySessionPolicy.Marker.exchanging(previous: original)
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(exchanging, active: nil) == nil,
            "No active session means the exchange did not persist a new session."
        )
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(exchanging, active: refreshed) == nil,
            "The pre-exchange session must not be marked as a recovery session."
        )
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(exchanging, active: newSession)
                == .interrupted(newSession),
            "The active session alone does not prove a pending recovery callback succeeded."
        )
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(.interrupted(newSession), active: newSession)
                == .interrupted(newSession),
            "Relaunching again does not promote a previously interrupted exchange."
        )
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(
                .exchanging(previous: nil), active: refreshed
            ) == .interrupted(refreshed),
            "An exchange without a previous session must not enable the password form on relaunch."
        )

        let interruptedRecovery = EmailRecoverySessionPolicy.Marker.exchanging(
            previous: original, wasRecovering: true
        )
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(interruptedRecovery, active: refreshed)
                == .recovering(refreshed),
            "A second interrupted link keeps the already-open recovery form for the unchanged session."
        )
        let legacyPrevious = EmailRecoverySessionPolicy.Identity(ownerID: recoveryUser, sessionID: nil)
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(
                .exchanging(previous: legacyPrevious, wasRecovering: true), active: refreshed
            ) == .interrupted(refreshed),
            "An interrupted exchange without a stable previous session ID stays fenced."
        )

        let legacyNoSession = EmailRecoverySessionPolicy.Identity(
            ownerID: recoveryUser, sessionID: nil
        )
        let legacyMarker = EmailRecoverySessionPolicy.Marker.recovering(legacyNoSession)
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(legacyMarker, active: refreshed)
                == .interrupted(refreshed),
            "A same-owner legacy marker without a session ID keeps its recovery fence conservatively."
        )
        let markerWithSession = EmailRecoverySessionPolicy.Marker.recovering(original)
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(markerWithSession, active: legacyNoSession)
                == .interrupted(legacyNoSession),
            "A same-owner active identity without a session ID keeps the existing fence conservatively."
        )
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(
                .recovering(EmailRecoverySessionPolicy.Identity(ownerID: otherUser, sessionID: nil)),
                active: legacyNoSession
            ) == nil,
            "A legacy nil session ID must not carry a committed fence across owners."
        )

        let ownerAndSessionSwapped = EmailRecoverySessionPolicy.Marker.recovering(
            EmailRecoverySessionPolicy.Identity(ownerID: otherUser, sessionID: refreshedSession)
        )
        precondition(
            EmailRecoverySessionPolicy.markerForActiveSession(
                ownerAndSessionSwapped,
                active: EmailRecoverySessionPolicy.Identity(ownerID: recoveryUser, sessionID: recoverySession)
            ) == nil,
            "Changing both owner and session must release the old committed recovery marker."
        )

        try await verifyPKCEStorageIsolation()
        try await verifyEmailCallbackAndRateLimits()
        try await verifyVerifierStorageReadFailure()
        try await verifyOverlappingEmailOperations()
        print("Email recovery session markers, isolated PKCE storage, callback preflight, rate limits, and operation serialization passed.")
    }

    private static func verifyPKCEStorageIsolation() async throws {
        let sdkMemory = EphemeralAuthStorage()
        let verifierMemory = EphemeralAuthStorage()
        let sdk = SDKStorageActor(storage: AppAuthStorage(storage: sdkMemory, emailVerifierStorage: verifierMemory))
        let sessionKey = "sb-native-email-pkce-qa-auth-token"
        let verifierKey = NativeEmailPKCEContext.sdkVerifierKey(for: sessionKey)
        let nearbyKey = verifierKey + ".metadata"
        let preexistingSession = Data("existing synthetic session".utf8)
        let refreshedSession = Data("updated synthetic session".utf8)
        let oauthVerifier = Data("unscoped synthetic OAuth or legacy verifier".utf8)
        let signupVerifier = Data("synthetic signup verifier".utf8)
        let recoveryVerifier = Data("synthetic recovery verifier".utf8)
        let metadata = Data("unrelated SDK metadata".utf8)
        precondition(verifierKey == sessionKey + "-code-verifier")
        try await sdk.store(preexistingSession, key: sessionKey)
        try await sdk.store(oauthVerifier, key: verifierKey)

        try await NativeEmailPKCEContext.$flow.withValue(.recovery) {
            expect(try await sdk.retrieve(verifierKey), nil, "A scoped recovery lookup must reject an unscoped legacy verifier.")
            expect(try await sdk.retrieve(sessionKey), preexistingSession, "A recovery lookup must keep the exact shared session.")
            try await sdk.store(metadata, key: nearbyKey)
            let detachedVerifier = try await Task.detached { try await sdk.retrieve(verifierKey) }.value
            expect(detachedVerifier, oauthVerifier, "Detached work must not inherit the email scope.")
        }
        try await NativeEmailPKCEContext.$flow.withValue(.signupConfirmation) {
            expect(try await sdk.retrieve(verifierKey), nil, "A scoped signup lookup must reject an unscoped legacy verifier.")
        }
        expect(try sdkMemory.retrieve(key: nearbyKey), metadata, "Only the exact verifier suffix may be remapped.")

        let rendezvous = PKCEStorageRendezvous()
        async let signup: Void = NativeEmailPKCEContext.$flow.withValue(.signupConfirmation) {
            try await sdk.store(signupVerifier, key: verifierKey)
            await rendezvous.meet()
            expect(try await sdk.retrieve(verifierKey), signupVerifier, "Signup must retain its own slot across actor hops.")
        }
        async let recovery: Void = NativeEmailPKCEContext.$flow.withValue(.recovery) {
            try await sdk.store(recoveryVerifier, key: verifierKey)
            await rendezvous.meet()
            expect(try await sdk.retrieve(verifierKey), recoveryVerifier, "Recovery must retain its own slot across actor hops.")
        }
        _ = try await (signup, recovery)
        precondition(NativeEmailPKCEContext.flow == nil, "The email scope must end with its task.")
        expect(try await sdk.retrieve(verifierKey), oauthVerifier, "Email scopes must preserve the unscoped OAuth verifier.")
        let recoverySlot = NativeEmailPKCEContext.$flow.withValue(.recovery) { NativeEmailPKCEContext.storageKey(verifierKey) }
        let signupSlot = NativeEmailPKCEContext.$flow.withValue(.signupConfirmation) { NativeEmailPKCEContext.storageKey(verifierKey) }
        expect(try sdkMemory.retrieve(key: recoverySlot), nil, "Recovery verifiers must not use SDK Keychain storage.")
        expect(try sdkMemory.retrieve(key: signupSlot), nil, "Signup verifiers must not use SDK Keychain storage.")
        expect(try verifierMemory.retrieve(key: recoverySlot), recoveryVerifier, "Recovery must use the dedicated verifier storage.")
        expect(try verifierMemory.retrieve(key: signupSlot), signupVerifier, "Signup must use the dedicated verifier storage.")
        expect(try sdkMemory.retrieve(key: verifierKey), oauthVerifier, "Google must retain the original SDK verifier and storage.")
        expect(try verifierMemory.retrieve(key: verifierKey), nil, "Unscoped Google verifiers do not enter the email store.")
        expect(try verifierMemory.retrieve(key: sessionKey), nil, "SDK sessions do not enter the email store.")

        try await NativeEmailPKCEContext.$flow.withValue(.recovery) {
            try await sdk.store(refreshedSession, key: sessionKey)
            try await sdk.remove(verifierKey)
            expect(try await sdk.retrieve(verifierKey), nil, "Completing recovery must remove only its own slot.")
        }
        try await NativeEmailPKCEContext.$flow.withValue(.signupConfirmation) {
            expect(try await sdk.retrieve(verifierKey), signupVerifier, "Removing recovery must preserve signup.")
            expect(try await sdk.retrieve(sessionKey), refreshedSession, "Signup must see the same updated session key.")
            try await sdk.remove(verifierKey)
        }
        expect(try sdkMemory.retrieve(key: sessionKey), refreshedSession, "The same SDK session bytes must remain at the original key.")
        expect(try verifierMemory.retrieve(key: sessionKey), nil, "A session refresh must preserve the SDK store.")
        expect(try await sdk.retrieve(verifierKey), oauthVerifier, "Removing either email verifier must preserve OAuth.")
        expect(try await sdk.retrieve(nearbyKey), metadata, "Removing the verifier must preserve adjacent keys.")
    }

    private static func expect(_ actual: Data?, _ expected: Data?, _ message: String) {
        precondition(actual == expected, message)
    }

    private static func verifyEmailCallbackAndRateLimits() async throws {
        let key = PKCEBackendHarness.verifierKey
        let storage = PKCEBackendHarness.appAuthStorage
        let url = URL(string: "pkce-test://callback?code=synthetic")!
        let oauthVerifier = Data("unscoped OAuth verifier".utf8)
        let signupVerifier = Data("original signup verifier".utf8)
        let recoveryVerifier = Data("original recovery verifier".utf8)
        let rejectedVerifier = Data("unacknowledged challenge".utf8)
        let currentSession = Data("current shared session".utf8)
        try storage.store(key: key, value: oauthVerifier)
        try storage.store(key: PKCEBackendHarness.sessionKey, value: currentSession)
        let kinds: [NativeEmailAuthCallbackKind] = [.signupConfirmation, .recovery]
        for kind in kinds {
            do {
                _ = try await PKCEBackendHarness.emailCallbackSession(url, kind: kind)
                preconditionFailure("The SDK callback must reject a missing scoped verifier.")
            } catch NativeEmailAuthCallbackError.verifierMissing {}
        }
        try NativeEmailPKCEContext.$flow.withValue(.recovery) { try storage.store(key: key, value: Data()) }
        do {
            _ = try await PKCEBackendHarness.emailCallbackSession(url, kind: .recovery)
            preconditionFailure("An empty scoped verifier must be rejected before SDK dispatch.")
        } catch NativeEmailAuthCallbackError.verifierMissing {}
        let priorExchanges = await PKCEBackendHarness.client.auth.exchangeCalls
        precondition(priorExchanges == 0, "Neither email flow may dispatch the SDK with a missing or empty verifier.")
        expect(try storage.retrieve(key: PKCEBackendHarness.sessionKey), currentSession, "Missing email verifiers must preserve the shared session.")

        try await PKCEBackendHarness.requestEmailAuth(kind: .signupConfirmation) { client in
            try await client.auth.storeVerifier(signupVerifier)
        }
        try await PKCEBackendHarness.requestEmailAuth(kind: .recovery) { client in
            try await client.auth.storeVerifier(recoveryVerifier)
        }
        do {
            let _: Void = try await PKCEBackendHarness.requestEmailAuth(kind: .signupConfirmation) { client in
                try await client.auth.storeVerifier(rejectedVerifier)
                throw AuthError(errorCode: .overEmailSendRateLimit)
            }
            preconditionFailure("A definite rate-limit response must still reach the caller.")
        } catch let error as AuthError {
            precondition(error.errorCode == .overEmailSendRateLimit)
        }
        try NativeEmailPKCEContext.$flow.withValue(.signupConfirmation) {
            expect(try storage.retrieve(key: key), signupVerifier, "A rate-limited resend must preserve the original confirmation link.")
        }
        _ = try await PKCEBackendHarness.emailCallbackSession(url, kind: .recovery)
        let afterRecovery = await PKCEBackendHarness.client.auth.exchangedVerifiers
        precondition(afterRecovery == [recoveryVerifier], "Dispatch must read the exact recovery verifier.")
        do {
            let _: Void = try await PKCEBackendHarness.requestEmailAuth(kind: .recovery) { client in
                try await client.auth.storeVerifier(rejectedVerifier)
                throw AuthError(errorCode: .overRequestRateLimit)
            }
            preconditionFailure("A definite rate-limit response must still reach the caller.")
        } catch let error as AuthError {
            precondition(error.errorCode == .overRequestRateLimit)
        }
        try NativeEmailPKCEContext.$flow.withValue(.recovery) {
            expect(try storage.retrieve(key: key), nil, "A rejected request with no prior verifier must remove only its new slot.")
        }
        _ = try await PKCEBackendHarness.emailCallbackSession(url, kind: .signupConfirmation)
        let allExchanges = await PKCEBackendHarness.client.auth.exchangedVerifiers
        precondition(allExchanges == [recoveryVerifier, signupVerifier])
        expect(try storage.retrieve(key: key), oauthVerifier, "Both email operations must leave the third, unscoped OAuth slot untouched.")
        expect(try storage.retrieve(key: PKCEBackendHarness.sessionKey), currentSession, "Verifier work must preserve the original SDK session key.")
    }

    private static func verifyVerifierStorageReadFailure() async throws {
        let key = PKCEBackendHarness.verifierKey
        let sessionKey = PKCEBackendHarness.sessionKey
        let session = try PKCEBackendHarness.sdkMemory.retrieve(key: sessionKey)
        let oauthVerifier = try PKCEBackendHarness.sdkMemory.retrieve(key: key)
        let exchanges = await PKCEBackendHarness.client.auth.exchangeCalls
        let url = URL(string: "pkce-test://callback?code=synthetic")!
        PKCEBackendHarness.verifierMemory.setReadFailure(true)
        defer { PKCEBackendHarness.verifierMemory.setReadFailure(false) }
        do {
            _ = try await PKCEBackendHarness.emailCallbackSession(url, kind: .recovery)
            preconditionFailure("A non-missing storage error must stop callback dispatch.")
        } catch EmailVerifierMemoryFixture.StorageError.readDenied {}
        let subsequentExchanges = await PKCEBackendHarness.client.auth.exchangeCalls
        precondition(exchanges == subsequentExchanges, "An inaccessible verifier store must stop before SDK exchange.")
        expect(try PKCEBackendHarness.appAuthStorage.retrieve(key: sessionKey), session, "Email storage failure must not affect reading the SDK session.")
        expect(try PKCEBackendHarness.appAuthStorage.retrieve(key: key), oauthVerifier, "Email storage failure must not affect Google’s SDK verifier.")
    }

    private static func verifyOverlappingEmailOperations() async throws {
        let latch = PKCEOperationLatch()
        let key = PKCEBackendHarness.verifierKey
        let original = Data("in-flight recovery verifier".utf8)
        let next = Data("subsequent confirmation verifier".utf8)
        async let first: Void = PKCEBackendHarness.requestEmailAuth(kind: .recovery) { client in
            try await client.auth.storeVerifier(original)
            await latch.pause()
            precondition(NativeEmailPKCEContext.flow == .recovery)
            expect(try PKCEBackendHarness.appAuthStorage.retrieve(key: key), original, "A busy rejection must not overwrite the first request.")
        }
        await latch.waitForOperation()
        let kinds: [NativeEmailAuthCallbackKind] = [.recovery, .signupConfirmation]
        for kind in kinds {
            do {
                let _: Void = try await PKCEBackendHarness.requestEmailAuth(kind: kind) { _ in
                    preconditionFailure("An overlapping email request must not reach SDK dispatch.")
                }
                preconditionFailure("An overlapping email request should be rejected.")
            } catch NativeEmailAuthCallbackError.requestInProgress {}
        }
        let url = URL(string: "pkce-test://callback?code=synthetic")!
        do {
            _ = try await PKCEBackendHarness.emailCallbackSession(url, kind: .recovery)
            preconditionFailure("A callback must await a separate user retry while an email request is active.")
        } catch NativeEmailAuthCallbackError.requestInProgress {}
        await latch.release()
        try await first

        try await PKCEBackendHarness.requestEmailAuth(kind: .signupConfirmation) { client in
            try await client.auth.storeVerifier(next)
        }
        try NativeEmailPKCEContext.$flow.withValue(.signupConfirmation) {
            expect(try PKCEBackendHarness.appAuthStorage.retrieve(key: key), next, "The next request must succeed after the first finishes.")
        }
    }
}
