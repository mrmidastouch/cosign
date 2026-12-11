func revoke(_ app: AppAuthStorage, _ expected: EmailRecoverySessionPolicy.Identity) throws -> Bool {
    try app.invalidateAppleSession(.init(identity: expected, subject: Fixture.subject), key: Fixture.key) != nil
}

final class MemoryAuthStorage: AuthLocalStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    private var pause: (read: DispatchSemaphore, resume: DispatchSemaphore)?

    func pauseNextRead() -> (read: DispatchSemaphore, resume: DispatchSemaphore) {
        let signals = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        lock.withLock { pause = signals }
        return signals
    }

    func store(key: String, value: Data) throws { lock.withLock { values[key] = value } }

    func retrieve(key: String) throws -> Data? {
        let (value, signals) = lock.withLock {
            let signals = pause
            pause = nil
            return (values[key], signals)
        }
        if let signals {
            signals.read.signal()
            guard signals.resume.wait(timeout: .now() + 5) == .success else {
                throw FixtureError.expected
            }
        }
        return value
    }

    func remove(key: String) throws {
        lock.withLock { _ = values.removeValue(forKey: key) }
    }
}

enum FixtureError: Error { case expected }

final class ResultRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var success = false
    func record(_ value: Bool) { lock.withLock { success = value } }
    func read() -> Bool { lock.withLock { success } }
}

enum Fixture {
    static let key = "sb-local-auth-token"
    static let subject = "apple-subject"
    static let owner = UUID()
    static let otherOwner = UUID()
    static let revokedID = UUID()
    static let freshID = UUID()
    static let revoked = makeSession(owner: owner, sessionID: revokedID, token: "original")
    static let refreshed = makeSession(owner: owner, sessionID: revokedID, token: "refreshed")
    static let newOwner = makeSession(owner: otherOwner, sessionID: UUID(), token: "other-owner")
    static let newSession = makeSession(owner: owner, sessionID: freshID, token: "same-owner-new-session")
    static let expected = EmailAuthService.recoveryIdentity(revoked)

    static func makeSession(owner: UUID, sessionID: UUID, token: String,
                            providers: [String] = ["apple", "google"], method: String = "oauth",
                            appleSubject: String = subject) -> Session {
        let payload = try! JSONSerialization.data(withJSONObject: [
            "session_id": sessionID.uuidString, "amr": [["method": method]],
        ])
        let identities = providers.map { provider in
            UserIdentity(id: provider == "apple" ? appleSubject : "google-subject", userId: owner, provider: provider)
        }
        let jwtPayload = payload.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return Session(accessToken: "header.\(jwtPayload).\(token)", refreshToken: token,
                       expiresAt: Date().addingTimeInterval(3600).timeIntervalSince1970, user: User(id: owner, identities: identities))
    }

    static func encoded(_ session: Session) throws -> Data {
        try JSONEncoder().encode(session)
    }

    static func setup(_ session: Session?) throws -> (AppAuthStorage, MemoryAuthStorage, MemoryAuthStorage) {
        let sdk = MemoryAuthStorage()
        let verifier = MemoryAuthStorage()
        let app = AppAuthStorage(storage: sdk, emailVerifierStorage: verifier)
        if let session { try app.store(key: key, value: encoded(session)) }
        return (app, sdk, verifier)
    }

    static func stored(_ app: AppAuthStorage, key: String = key) throws -> Session? {
        guard let data = try app.retrieve(key: key) else { return nil }
        return try JSONDecoder().decode(Session.self, from: data)
    }

    static func check(_ condition: Bool, _ label: String) {
        guard condition else { FileHandle.standardError.write(Data("FAIL \(label)\n".utf8)); exit(1) }
        print("PASS \(label)")
    }

    static func proceed() throws {
        do {
            let (app, _, _) = try setup(refreshed)
            let token = try app.invalidateAppleSession(.init(identity: expected, subject: subject), key: key)
            check(token == refreshed.accessToken, "matches the exact revoked session after rotation and returns its current token")
            check(try stored(app) == nil, "clears only the active matching stored session")
            try? app.store(key: key, value: encoded(refreshed))
            check(try stored(app) == nil, "suppresses late refresh of the revoked session")
            try app.store(key: key, value: encoded(newSession))
            check(try stored(app) == newSession, "accepts a newly signed-in session for the same owner")
            try? app.store(key: key, value: encoded(revoked))
            check(try stored(app) == newSession, "keeps the old refresh blocked after a fresh sign-in")
        }
        do {
            let (app, _, _) = try setup(newOwner)
            check(try !revoke(app, expected), "CAS mismatch reports no removal for a replacement owner")
            try? app.store(key: key, value: encoded(refreshed))
            check(try stored(app) == newOwner, "replacement owner survives late revocation and late old refresh")
        }
        do {
            let (app, _, _) = try setup(newSession)
            check(try !revoke(app, expected), "CAS mismatch reports no removal for a same-owner replacement")
            try? app.store(key: key, value: encoded(refreshed))
            check(try stored(app) == newSession, "same-owner new session survives the delayed refresh")
        }
        do {
            let (app, _, _) = try setup(nil)
            check(try !revoke(app, expected), "CAS mismatch reports no removal for a missing current session")
            try? app.store(key: key, value: encoded(refreshed))
            check(try stored(app) == nil, "missing current session still blocks the revoked session write")
        }
        do {
            let (app, sdk, _) = try setup(revoked)
            let signals = sdk.pauseNextRead()
            let removalFinished = DispatchSemaphore(value: 0)
            let writerStarted = DispatchSemaphore(value: 0)
            let writerFinished = DispatchSemaphore(value: 0)
            let removal = ResultRecorder()
            let writer = ResultRecorder()
            DispatchQueue.global().async {
                removal.record((try? revoke(app, expected)) == true)
                removalFinished.signal()
            }
            check(signals.read.wait(timeout: .now() + .seconds(5)) == .success,
                  "revocation reached the storage read while holding the compare-and-swap lock")
            DispatchQueue.global().async {
                writerStarted.signal()
                do {
                    try app.store(key: key, value: encoded(newOwner))
                    writer.record(true)
                } catch {}
                writerFinished.signal()
            }
            check(writerStarted.wait(timeout: .now() + .seconds(5)) == .success,
                  "concurrent sign-in writer started while the compare-and-swap was paused")
            check(writerFinished.wait(timeout: .now() + .milliseconds(30)) == .timedOut,
                  "replacement cannot write between the compare and removal")
            signals.resume.signal()
            check(removalFinished.wait(timeout: .now() + .seconds(5)) == .success
                  && writerFinished.wait(timeout: .now() + .seconds(5)) == .success
                  && removal.read() && writer.read(),
                  "compare-and-swap and concurrent sign-in both completed")
            try? app.store(key: key, value: encoded(refreshed))
            check(try stored(app) == newOwner,
                  "concurrent replacement remains stored after the old refresh")
        }

        do {
            let (app, _, _) = try setup(revoked)
            check(try app.appleCredentialCheck(key: key) == nil,
                  "linked Apple identity with another OAuth provider does not imply Apple sign-in")
            try app.rememberAppleSession(revoked, subject: "different-apple-subject", key: key)
            check(try app.appleCredentialCheck(key: key) == nil,
                  "unmatched Apple provider subject cannot bind")
            try app.rememberAppleSession(revoked, subject: subject, key: key)
            let checkRequest = try app.appleCredentialCheck(key: key)
            check(checkRequest == .init(identity: expected, subject: subject),
                  "verified subject binds the exact persisted multi-identity session")
            try app.store(key: key, value: encoded(refreshed))
            check(try app.appleCredentialCheck(key: key) == checkRequest,
                  "verified marker survives refresh of the same exact session")
            let changed = makeSession(owner: owner, sessionID: revokedID, token: "different-subject",
                                      providers: ["apple"], appleSubject: "changed-apple-subject")
            try app.store(key: key, value: encoded(changed))
            check(try app.appleCredentialCheck(key: key) == nil,
                  "same-session Apple subject replacement cannot fall back to legacy recognition")
            check(try app.invalidateAppleSession(checkRequest!, key: key) == nil && stored(app) == changed,
                  "changed Apple subject defeats the late compare-and-swap request")
        }
        do {
            let (app, _, _) = try setup(newSession)
            try app.rememberAppleSession(revoked, subject: subject, key: key)
            check(try app.appleCredentialCheck(key: key) == nil,
                  "late native sign-in result cannot bind a same-owner replacement session")
        }
        do {
            let appleOnlyOAuth = makeSession(owner: owner, sessionID: revokedID, token: "apple-legacy",
                                             providers: ["apple"])
            let (app, _, _) = try setup(appleOnlyOAuth)
            check(try app.appleCredentialCheck(key: key) == .init(identity: expected, subject: subject),
                  "legacy Apple-only OAuth session can be identified without a marker")
            let appleOnlyPassword = makeSession(owner: owner, sessionID: revokedID, token: "apple-password",
                                                providers: ["apple"], method: "password")
            try app.store(key: key, value: encoded(appleOnlyPassword))
            check(try app.appleCredentialCheck(key: key) == nil,
                  "legacy password session with an Apple identity does not qualify")
            let noSessionID = Session(accessToken: "not-a-session-jwt", refreshToken: "fixture", expiresAt: 0,
                                      user: appleOnlyOAuth.user)
            try app.store(key: key, value: encoded(noSessionID))
            check(try app.appleCredentialCheck(key: key) == nil,
                  "session without an exact session ID cannot qualify")
        }
        do {
            let (app, _, verifier) = try setup(revoked)
            _ = try revoke(app, expected)
            let verifierKey = NativeEmailPKCEContext.sdkVerifierKey(for: key)
            let verifierValue = Data("synthetic-verifier".utf8)
            try NativeEmailPKCEContext.$flow.withValue(.recovery) {
                try app.store(key: verifierKey, value: verifierValue)
                check(try app.retrieve(key: verifierKey) == verifierValue,
                      "email PKCE verifier remains independently mapped and writable")
            }
            check(try verifier.retrieve(key: verifierKey + ".email-recovery") == verifierValue,
                  "email PKCE uses its existing verifier store")
        }
    }
}

do {
    try Fixture.proceed()
} catch {
    FileHandle.standardError.write(Data("Unexpected fixture error: \(error)\n".utf8))
    exit(1)
}
