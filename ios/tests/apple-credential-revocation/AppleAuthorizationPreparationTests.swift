@MainActor private final class Bundle {
    static let main = Bundle()
    var infoDictionary: [String: Any]?
}

@MainActor private enum NativeSocialAuthConfiguration {
    enum Provider { case apple }

    static func isEnabled(_ provider: Provider) -> Bool {
        ApplePreparationTransport.active?.appleSignInEnabled == true
    }
}

@MainActor private final class AppleIDAuthorizationPresenter {
    static let shared = AppleIDAuthorizationPresenter()

    func authorize(forceReauthentication: Bool, requestIdentityDetails: Bool = true) async throws -> AppleIDTokenResult {
        let transport = ApplePreparationTransport.active!
        precondition(forceReauthentication && !requestIdentityDetails)
        transport.calls.append(.apple)
        transport.afterApplePrompt?()
        return try transport.appleReply.get()
    }
}

@MainActor private enum CosignBackend {
    static var client: SupabaseClient {
        get throws { SupabaseClient(accessToken: nil, session: .shared) }
    }

    static func client(accessToken: String, session: URLSession = .shared) throws -> SupabaseClient {
        SupabaseClient(accessToken: accessToken, session: session)
    }
}

@MainActor private struct SupabaseClient {
    @MainActor struct Auth {
        var currentSession: Session? { ApplePreparationTransport.active?.currentSession }
    }

    @MainActor struct ReadinessRequest {
        struct Response { let value: Bool }

        let token: String

        func execute() async throws -> Response {
            let transport = ApplePreparationTransport.active!
            transport.calls.append(.readiness(token))
            transport.afterReadinessDispatch?()
            return Response(value: try transport.readinessReply.get())
        }
    }

    @MainActor struct Functions {
        struct Options<Body: Encodable> {
            let body: Body
            let timeoutInterval: TimeInterval
        }

        let token: String?
        let session: URLSession

        func invoke<Body: Encodable, Value: Decodable>(_ name: String, options: Options<Body>) async throws -> Value {
            precondition(name == "apple-sign-in-revocation")
            precondition(options.timeoutInterval == 8 && session.configuration.timeoutIntervalForResource == 8)
            precondition(session.configuration.timeoutIntervalForRequest == 8)
            precondition((session.configuration.urlCache?.diskCapacity ?? 0) == 0)
            precondition(session.delegate is AppleRevocationNoRedirects)
            let body = try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(options.body))
            guard body.count == 1, let code = body["authorization_code"], let token else {
                preconditionFailure("Only the authorization code belongs in the pinned capture request")
            }
            let transport = ApplePreparationTransport.active!
            transport.calls.append(.capture(token, code))
            transport.afterCaptureDispatch?()
            let ack = try transport.captureReply.get()
            return try JSONDecoder().decode(Value.self, from: JSONEncoder().encode(["ok": ack]))
        }
    }

    let accessToken: String?
    let session: URLSession
    var auth: Auth { Auth() }
    var functions: Functions { Functions(token: accessToken, session: session) }

    func rpc(_ name: String) -> ReadinessRequest {
        precondition(name == "get_my_apple_sign_in_revocation_readiness")
        return ReadinessRequest(token: accessToken!)
    }
}

@MainActor private final class ApplePreparationTransport {
    enum Call: Equatable {
        case apple
        case capture(String, String)
        case readiness(String)
    }

    static var active: ApplePreparationTransport?
    static let subject = "apple-fixture-subject"
    static let code = "fixture-one-use-code"

    let owner = UUID()
    let sessionID = UUID()
    var calls: [Call] = []
    var currentSession: Session?
    var appleSignInEnabled = true
    var afterApplePrompt: (() -> Void)?
    var afterCaptureDispatch: (() -> Void)?
    var afterReadinessDispatch: (() -> Void)?
    var captureReply: Result<Bool, Error> = .success(true)
    var readinessReply: Result<Bool, Error> = .success(false)
    var appleReply: Result<AppleIDTokenResult, Error> = .success(credential())

    init() {
        currentSession = session()
        Self.active = self
        Bundle.main.infoDictionary = [
            "COSIGN_ENABLE_APPLE_REVOCATION_CAPTURE": "YES",
            "COSIGN_BACKEND_ENVIRONMENT": "staging",
            "COSIGN_SUPABASE_URL": "https://\(SupabaseBackendHostPolicy.stagingProjectHost)",
        ]
    }

    static func credential(subject: String = subject, code: String? = code) -> AppleIDTokenResult {
        .init(identityToken: "synthetic-token", rawNonce: "synthetic-nonce",
              subject: subject, authorizationCode: code.map { Data($0.utf8) })
    }

    func session(subject: String? = subject, owner: UUID? = nil, id: UUID? = nil, tokenSuffix: String = "initial") -> Session {
        let owner = owner ?? self.owner
        let data = try! JSONEncoder().encode(["session_id": (id ?? sessionID).uuidString])
        let identities = subject.map { [UserIdentity(id: $0, userId: owner, provider: "apple")] }
        let jwtPayload = data.base64EncodedString().replacingOccurrences(of: "=", with: "")
        return Session(accessToken: "header.\(jwtPayload).\(tokenSuffix)", refreshToken: "synthetic-refresh",
                       expiresAt: 4_000_000_000, user: User(id: owner, identities: identities))
    }

    var identity: EmailRecoverySessionPolicy.Identity { .init(ownerID: owner, sessionID: sessionID) }
    var token: String { session().accessToken }
}

@MainActor private final class PreparationViewFixture {
    enum ScenePhase { case active, background }

    let identity: EmailRecoverySessionPolicy.Identity
    let mayPrepare: Bool
    var scenePhase = ScenePhase.active
    var readiness = Readiness.checking
    var feedback: String?
    var lookupID = UUID()
    var preparationID: UUID?

    init(identity: EmailRecoverySessionPolicy.Identity, mayPrepare: Bool = true) {
        self.identity = identity
        self.mayPrepare = mayPrepare
    }

    // Insert preparation view methods.

    func check() async { await loadReadiness() }

    func start() async {
        let operation = UUID()
        preparationID = operation
        await prepare(operation)
    }

    func invoke(operation: UUID) async { await prepare(operation) }
}

@main @MainActor private enum AppleAuthorizationPreparationTests {
    static func main() async throws {
        try await verifyDisabledAndInvalidInputs()
        try await verifyBoundCaptureAndReadiness()
        try await verifySessionChangesAndAcknowledgement()
        await verifyViewReadbackAfterResponseLoss()
        await verifyViewFences()
        print("Native Apple preparation passed exact session, one-use code and response-loss readback checks.")
    }

    private static func verifyDisabledAndInvalidInputs() async throws {
        let transport = ApplePreparationTransport()
        Bundle.main.infoDictionary?["COSIGN_ENABLE_APPLE_REVOCATION_CAPTURE"] = "NO"
        do {
            try await NativeAppleRevocationCapture.prepare(expected: transport.identity)
            preconditionFailure("The opt-in must gate Apple authorization")
        } catch NativeSocialAuthError.unavailable {}
        Bundle.main.infoDictionary?["COSIGN_ENABLE_APPLE_REVOCATION_CAPTURE"] = "YES"
        Bundle.main.infoDictionary?["COSIGN_SUPABASE_URL"] = "https://\(SupabaseBackendHostPolicy.stagingCustomHost)"
        do {
            _ = try await NativeAppleRevocationCapture.readiness(expected: transport.identity)
            preconditionFailure("The custom host must not use Apple revocation capture")
        } catch NativeSocialAuthError.unavailable {}
        Bundle.main.infoDictionary?["COSIGN_SUPABASE_URL"] = "https://\(SupabaseBackendHostPolicy.stagingProjectHost)"
        transport.appleSignInEnabled = false
        do {
            try await NativeAppleRevocationCapture.prepare(expected: transport.identity)
            preconditionFailure("Disabled Apple sign-in must gate preparation")
        } catch NativeSocialAuthError.unavailable {}
        transport.appleSignInEnabled = true
        do {
            try await NativeAppleRevocationCapture.prepare(expected: .init(ownerID: transport.owner, sessionID: nil))
            preconditionFailure("Missing session identifier must gate Apple authorization")
        } catch NativeReauthenticationError.activeSessionChanged {}
        transport.currentSession = transport.session(subject: nil)
        do {
            try await NativeAppleRevocationCapture.prepare(expected: transport.identity)
            preconditionFailure("The active owner must have a matching Apple identity")
        } catch NativeReauthenticationError.identityMismatch {}
        precondition(transport.calls.isEmpty)

        for malformed in [nil, Data(), Data([0xff]), Data("bad code".utf8), Data(repeating: 65, count: 2_049)] {
            precondition(NativeAppleRevocationCapture.body(for: malformed) == nil)
        }
        transport.currentSession = transport.session()
        transport.appleReply = .success(ApplePreparationTransport.credential(code: nil))
        do {
            try await NativeAppleRevocationCapture.prepare(expected: transport.identity)
            preconditionFailure("Missing authorization code must never be sent")
        } catch NativeSocialAuthError.callbackRejected {}
        precondition(transport.calls == [.apple])
    }

    private static func verifyBoundCaptureAndReadiness() async throws {
        let transport = ApplePreparationTransport()
        let initial = transport.currentSession
        try await NativeAppleRevocationCapture.prepare(expected: transport.identity)
        precondition(transport.currentSession == initial)
        transport.readinessReply = .success(true)
        let saved = try await NativeAppleRevocationCapture.readiness(expected: transport.identity)
        precondition(saved)
        precondition(transport.calls == [.apple, .capture(transport.token, ApplePreparationTransport.code), .readiness(transport.token)])

        transport.calls = []
        let refreshed = transport.session(tokenSuffix: "rotation")
        transport.afterApplePrompt = { [weak transport] in transport?.currentSession = refreshed }
        try await NativeAppleRevocationCapture.prepare(expected: transport.identity)
        precondition(transport.calls == [.apple, .capture(refreshed.accessToken, ApplePreparationTransport.code)])
    }

    private static func verifySessionChangesAndAcknowledgement() async throws {
        let transport = ApplePreparationTransport()
        transport.appleReply = .success(ApplePreparationTransport.credential(subject: "other-apple-subject"))
        do {
            try await NativeAppleRevocationCapture.prepare(expected: transport.identity)
            preconditionFailure("A different Apple account cannot prepare removal")
        } catch NativeReauthenticationError.identityMismatch {}
        precondition(transport.calls == [.apple])

        transport.calls = []
        transport.appleReply = .success(ApplePreparationTransport.credential())
        let replacement = transport.session(id: UUID())
        transport.afterApplePrompt = { [weak transport] in transport?.currentSession = replacement }
        do {
            try await NativeAppleRevocationCapture.prepare(expected: transport.identity)
            preconditionFailure("A late Apple callback cannot use a replacement Auth session")
        } catch NativeReauthenticationError.activeSessionChanged {}
        precondition(transport.calls == [.apple])
        transport.afterApplePrompt = nil
        transport.currentSession = transport.session()
        transport.calls = []
        transport.afterReadinessDispatch = { [weak transport] in transport?.currentSession = replacement }
        do {
            _ = try await NativeAppleRevocationCapture.readiness(expected: transport.identity)
            preconditionFailure("A late readback cannot update a replacement session")
        } catch NativeReauthenticationError.activeSessionChanged {}
        precondition(transport.calls == [.readiness(transport.token)])

        transport.afterReadinessDispatch = nil
        transport.currentSession = transport.session()
        transport.calls = []
        transport.captureReply = .success(false)
        do {
            try await NativeAppleRevocationCapture.prepare(expected: transport.identity)
            preconditionFailure("Capture must verify the acknowledgement")
        } catch NativeSocialAuthError.callbackRejected {}
        precondition(transport.calls == [.apple, .capture(transport.token, ApplePreparationTransport.code)])
    }

    private static func verifyViewReadbackAfterResponseLoss() async {
        let transport = ApplePreparationTransport()
        let view = PreparationViewFixture(identity: transport.identity)
        await view.check()
        precondition(view.readiness == .needsPreparation)
        transport.captureReply = .failure(URLError(.networkConnectionLost))
        transport.afterCaptureDispatch = { [weak transport] in transport?.readinessReply = .success(true) }
        await view.start()
        precondition(view.readiness == .saved && view.feedback == nil && view.preparationID == nil)
        precondition(transport.calls == [
            .readiness(transport.token), .apple, .capture(transport.token, ApplePreparationTransport.code), .readiness(transport.token),
        ])
        await view.invoke(operation: UUID())
        precondition(transport.calls.count == 4)
    }

    private static func verifyViewFences() async {
        let transport = ApplePreparationTransport()
        let view = PreparationViewFixture(identity: transport.identity)
        view.scenePhase = .background
        await view.check()
        await view.invoke(operation: UUID())
        precondition(transport.calls.isEmpty)

        view.scenePhase = .active
        transport.afterReadinessDispatch = { [weak view] in view?.lookupID = UUID() }
        await view.check()
        precondition(view.readiness == .checking)
        transport.afterReadinessDispatch = nil
        await view.check()
        precondition(view.readiness == .needsPreparation)
        transport.calls = []
        transport.appleReply = .success(ApplePreparationTransport.credential(subject: "other-subject"))
        await view.start()
        precondition(view.feedback == "Choose the Apple account already linked to Cosign.")
        precondition(view.preparationID == nil && transport.calls == [.apple])

        transport.calls = []
        transport.appleReply = .failure(CancellationError())
        await view.start()
        precondition(view.feedback == nil && view.preparationID == nil && transport.calls == [.apple])
        transport.calls = []
        transport.appleReply = .success(ApplePreparationTransport.credential())
        let newer = UUID()
        transport.afterCaptureDispatch = { [weak view] in view?.preparationID = newer }
        await view.start()
        precondition(transport.calls == [.apple, .capture(transport.token, ApplePreparationTransport.code)])
        precondition(view.preparationID == newer && view.readiness == .needsPreparation)
    }
}
